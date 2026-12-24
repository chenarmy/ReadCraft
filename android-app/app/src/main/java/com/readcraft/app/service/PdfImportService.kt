package com.readcraft.app.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.readcraft.app.MainActivity
import com.readcraft.app.R

/**
 * PDF 识别课文、从网络目录下载教材时开一个前台服务：通知栏显示进度，用户切到别的 App 或锁屏时继续跑。
 * 任务由 Application 级的 [com.readcraft.app.pdf.PdfImportQueue] / [com.readcraft.app.data.RemoteCatalogRepository] 执行，
 * 这里只负责通知；谁在用就 acquire，用完 release，都没人在用时才停。
 */
class PdfImportService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = buildNotification(this, "正在处理教材 PDF", "下载和识别都会在后台继续，可以离开 App")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        return START_STICKY
    }

    companion object {
        const val CHANNEL_ID = "pdf_import"
        const val NOTIFICATION_ID = 4201
        const val FINISHED_NOTIFICATION_ID = 4202

        fun start(context: Context) {
            val intent = Intent(context, PdfImportService::class.java)
            // Android 12+ 在应用退到后台后不允许启动前台服务；启动失败也不影响识别本身（只是没有通知栏进度）
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            }
        }

        /** 有几个流程要靠这个前台服务保活（识别队列、后台下载）；归零才真正停掉 */
        private var holders = 0

        /** 识别队列或下载开始：前台服务 +1。App 在后台时系统不让启动也没关系，只是没有通知栏进度 */
        fun acquire(context: Context) {
            holders += 1
            start(context)
        }

        /** 识别队列或下载结束：-1，没有别的流程在用时就停掉 */
        fun release(context: Context) {
            holders = (holders - 1).coerceAtLeast(0)
            if (holders == 0) stop(context)
        }

        /**
         * 后台下载结束后的通知（不常驻，点一下就消失）：用户不在 App 里时也知道下载完了或没下成。
         * 没有通知权限时 notify 会抛 SecurityException，跳过即可。
         */
        fun notifyFinished(context: Context, title: String, text: String) {
            ensureChannel(context)
            val launch = PendingIntent.getActivity(
                context,
                0,
                Intent(context, MainActivity::class.java),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val notification = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_notification_import)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(NotificationCompat.BigTextStyle().bigText(text))
                .setAutoCancel(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(launch)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .build()
            runCatching { NotificationManagerCompat.from(context).notify(FINISHED_NOTIFICATION_ID, notification) }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, PdfImportService::class.java))
            NotificationManagerCompat.from(context).cancel(NOTIFICATION_ID)
        }

        fun update(context: Context, fileName: String, text: String, progress: Int = -1, max: Int = -1) {
            ensureChannel(context)
            val manager = NotificationManagerCompat.from(context)
            // 没有通知权限（Android 13+ 用户拒绝过）时 notify 会抛 SecurityException，直接跳过即可，任务本身不受影响
            runCatching { manager.notify(NOTIFICATION_ID, buildNotification(context, fileName, text, progress, max)) }
        }

        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(NotificationManager::class.java)
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "PDF 识别课文",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "识别教材 PDF 并拆成课文时的进度"
                    setShowBadge(false)
                }
                manager.createNotificationChannel(channel)
            }
        }

        private fun buildNotification(
            context: Context,
            title: String,
            text: String,
            progress: Int = -1,
            max: Int = -1
        ): Notification {
            ensureChannel(context)
            val launch = PendingIntent.getActivity(
                context,
                0,
                Intent(context, MainActivity::class.java),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val builder = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_notification_import)
                .setContentTitle(title)
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(launch)
                .setPriority(NotificationCompat.PRIORITY_LOW)
            if (progress >= 0 && max > 0) {
                builder.setProgress(max, progress.coerceIn(0, max), false)
            } else {
                builder.setProgress(0, 0, true)
            }
            return builder.build()
        }
    }
}
