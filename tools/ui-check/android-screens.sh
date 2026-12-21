#!/usr/bin/env bash
# 在 Android 模拟器里走一遍 App 的主要页面并截图，供人工检查间距、层次和有没有重叠。
# 由 .github/workflows/android-screens.yml 调用（workflow_dispatch），截图输出到 tools/ui-check/out/。
#
# 点击全靠「按文字找节点」：读取 uiautomator 导出的界面树，找到文字所在的节点，点它的中心。
# 这样不依赖写死的坐标，界面改了也不用改脚本。
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/tools/ui-check/out"
APK="$ROOT/android-app/app/build/outputs/apk/debug/app-debug.apk"
PKG=com.readcraft.app
mkdir -p "$OUT"

log() { echo "[screens] $*"; }

shot() {
  sleep "${2:-1}"
  adb exec-out screencap -p > "$OUT/$1.png"
  log "shot $1"
}

# 按文字或 content-desc 点击。$1=文字（精确匹配）$2=第几个匹配（从 1 开始；-1 表示最后一个，用来点底部 Tab）$3=等待秒数
# 返回码非 0 表示没找到，调用方决定是否继续。
tap_text() {
  python3 - "$1" "${2:-1}" <<'PY'
import re, subprocess, sys, time
want, occ = sys.argv[1], int(sys.argv[2])
xml = ''
for attempt in range(6):
    subprocess.run(['adb', 'shell', 'uiautomator', 'dump', '/sdcard/ui.xml'], capture_output=True)
    xml = subprocess.run(['adb', 'shell', 'cat', '/sdcard/ui.xml'], capture_output=True, text=True).stdout
    if xml.strip().startswith('<?xml'):
        break
    time.sleep(1)
nodes = re.findall(r'<node [^>]*>', xml)
def match(n, key):
    return re.search(r'%s="%s"' % (key, re.escape(want)), n) is not None
hits = [n for n in nodes if match(n, 'text') or match(n, 'content-desc')]
if not hits:
    print('NOT FOUND:', want)
    sys.exit(1)
node = hits[occ - 1] if occ > 0 else hits[occ]
m = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', node)
x1, y1, x2, y2 = map(int, m.groups())
subprocess.run(['adb', 'shell', 'input', 'tap', str((x1 + x2) // 2), str((y1 + y2) // 2)])
PY
  sleep "${3:-1}"
}

# 第一个文字以某个前缀开头的节点（比如篇目列表里的第一张卡）
tap_prefix() {
  python3 - "$1" <<'PY'
import re, subprocess, sys, time
prefix = sys.argv[1]
for attempt in range(6):
    subprocess.run(['adb', 'shell', 'uiautomator', 'dump', '/sdcard/ui.xml'], capture_output=True)
    xml = subprocess.run(['adb', 'shell', 'cat', '/sdcard/ui.xml'], capture_output=True, text=True).stdout
    if xml.strip().startswith('<?xml'):
        break
    time.sleep(1)
for n in re.findall(r'<node [^>]*>', xml):
    m = re.search(r'text="([^"]*)"', n)
    if m and m.group(1).startswith(prefix):
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n)
        x1, y1, x2, y2 = map(int, b.groups())
        subprocess.run(['adb', 'shell', 'input', 'tap', str((x1 + x2) // 2), str((y1 + y2) // 2)])
        sys.exit(0)
print('NOT FOUND prefix:', prefix)
sys.exit(1)
PY
  sleep 2
}

has_text() {
  python3 - "$1" <<'PY'
import re, subprocess, sys
subprocess.run(['adb', 'shell', 'uiautomator', 'dump', '/sdcard/ui.xml'], capture_output=True)
xml = subprocess.run(['adb', 'shell', 'cat', '/sdcard/ui.xml'], capture_output=True, text=True).stdout
sys.exit(0 if ('text="%s"' % sys.argv[1]) in xml or ('content-desc="%s"' % sys.argv[1]) in xml else 1)
PY
}

# 把一份现成的数据文件写进 App 的私有目录（debug 包才能 run-as），用来展示需要历史数据的页面。
# 文件里的 __NOW_*__ 占位符替换成相对当前时间的真实时间戳。
seed_db() {
  local now_ms=$(( $(date +%s) * 1000 ))
  adb shell am force-stop "$PKG"
  sed -e "s/__NOW_MS__/${now_ms}/g" \
      -e "s/__NOW_MINUS_1H_MS__/$((now_ms - 3600000))/g" \
      -e "s/__NOW_MINUS_2H_MS__/$((now_ms - 7200000))/g" \
      -e "s/__NOW_MINUS_3H_MS__/$((now_ms - 10800000))/g" \
      -e "s/__NOW_MINUS_1D_MS__/$((now_ms - 86400000))/g" \
      -e "s/__NOW_MINUS_2D_MS__/$((now_ms - 172800000))/g" \
      -e "s/__NOW_MINUS_3D_MS__/$((now_ms - 259200000))/g" \
      -e "s/__NOW_MINUS_5D_MS__/$((now_ms - 432000000))/g" \
      -e "s/__NOW_MINUS_7D_MS__/$((now_ms - 604800000))/g" \
      -e "s/__NOW_MINUS_10D_MS__/$((now_ms - 864000000))/g" \
      "$1" | adb exec-in run-as "$PKG" sh -c 'cat > files/readcraft_db.json'
  adb shell run-as "$PKG" sh -c "rm -f files/readcraft_db.json.tmp"
  log "seeded db from $(basename "$1")"
}

launch() {
  adb shell am force-stop "$PKG"
  sleep 1
  adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
  sleep 4
}

# ---------- 准备 ----------
node "$ROOT/tools/ui-check/make-seeds.mjs"
log "install"
adb install -r "$APK" >/dev/null
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 0
adb shell settings put system font_scale 1.0
adb shell wm density 440
adb shell wm size 1080x2280

# ---------- 1. 全新安装：引导 ----------
launch
shot 01-onboarding-step1 5
tap_text "我是家长，先设置" && shot 02-onboarding-step2
tap_text "去配置" && { shot 03-onboarding-settings; tap_text "返回" 1 1; }
tap_text "先跳过" && shot 04-onboarding-step3
tap_text "完成" 1 2

# ---------- 2. 今日：空状态 ----------
shot 05-today-empty 2

# ---------- 3. 背诵库：列表 → 预览 → 导入 ----------
tap_text "从背诵库选一篇" 1 4
shot 06-library-list 2
tap_prefix "《"
shot 07-library-preview 2
tap_text "导入并开始背诵" 1 4

# ---------- 4. 朗读页：背诵态三种遮盖 ----------
shot 08-practice-read 2
tap_text "遮住原文" && shot 09-practice-masked
tap_text "看首字" && shot 10-practice-first-char
tap_text "看原文" || true

# ---------- 5. 更多菜单、字号、朗读记录 ----------
tap_text "更多" && shot 11-practice-more
tap_text "关闭" || true
tap_text "字号" && { shot 12-practice-font; tap_text "大一些"; tap_text "大一些"; shot 13-practice-font-large; tap_text "好了"; }
tap_text "更多" && { tap_text "朗读记录" && shot 14-history-empty; tap_text "关闭" 1 1; }
adb shell input keyevent 4
sleep 1

# ---------- 6. 今日：有一篇 ----------
shot 15-today-one 2
tap_text "作业检查" 1 1 && shot 16-homework
tap_text "复习本" 1 1 && shot 17-review-empty
tap_text "今日" -1 2
tap_text "家长中心" 1 1 && { shot 18-parent-center; adb shell input swipe 540 1800 540 600 400; shot 19-parent-center-scrolled; adb shell input swipe 540 600 540 1800 400; tap_text "返回"; }

# ---------- 7. 带历史数据的页面：错句、结果态、逐字对照 ----------
seed_db "$ROOT/tools/ui-check/seed-result.json"
launch
shot 20-today-with-errors 2
tap_text "《静夜思》·李白" 1 3
shot 21-practice-pending 2
tap_text "去练一句" 1 1 || tap_text "《静夜思》·李白" 1 2
shot 22-result 2
tap_text "展开" 1 1 && shot 23-result-details 2
adb shell input swipe 540 1700 540 700 400
shot 24-result-scrolled
adb shell input keyevent 4
sleep 1
tap_text "复习本" 1 1 && shot 25-review-with-errors
tap_text "今日" -1 2

# ---------- 8. 长标题、很多段、大字号：最容易挤在一起的情况 ----------
seed_db "$ROOT/tools/ui-check/seed-stress.json"
launch
shot 30-stress-long-title 2
tap_prefix "《" || true
shot 31-stress-practice 2
tap_text "下一段" 1 1 || true
shot 32-stress-segment-switcher
adb shell input keyevent 4
adb shell settings put system font_scale 1.3
launch
shot 33-stress-large-font-today 2
tap_prefix "《" || true
shot 34-stress-large-font-practice
adb shell settings put system font_scale 1.0

log "done: $(ls "$OUT" | wc -l) screenshots"
ls -la "$OUT"
