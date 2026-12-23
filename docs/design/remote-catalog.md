# 网络目录（v1.6 设计）

## 1. 目标与边界

在「添加篇目 → 网络目录」里，浏览用户自己添加的目录，点一份教材 PDF 下载到本机，然后进入已有的「PDF 识别成课文」流程。

**版权边界**：App 不内置任何教材目录或教材文件。ChinaTextbook 等第三方仓库里的教材 PDF 受版权保护，不能打包进 App、也不能放进本公开仓库；用户可以在手机上自行添加有权使用的目录地址，配置只保存在本机。界面和 README 都写明「只添加你有权使用的目录；下载内容由第三方提供」。

## 2. 支持的目录地址

| 类型 | 例子 | 处理 |
| --- | --- | --- |
| GitHub 网页目录 | `https://github.com/owner/repo/tree/master/小学/语文` | 直接读取 tree 页面里嵌入的目录数据（`react-app.embeddedData`），不走有 60 次/小时限制的 contents API；子目录逐级浏览，文件地址用 `raw.githubusercontent.com` 拼出 |
| GitHub 仓库根 | `https://github.com/owner/repo` | 转成 `https://github.com/owner/repo/tree/HEAD`，按默认分支浏览 |
| GitHub API 目录 | `https://api.github.com/repos/owner/repo/contents/path?ref=main` | 仍支持，直接请求；未登录限流 60 次/小时，超限提示稍后再试 |
| JSON 索引 | `https://example.com/catalog.json` | 见下方格式，列出 PDF 文件 |

JSON 索引格式：

```json
{
  "name": "我的教材目录",
  "items": [
    { "title": "语文一年级上册", "url": "https://example.com/chinese-1a.pdf", "size": 10926278 }
  ]
}
```

也接受直接的数组形式 `[{"title":"...","url":"....pdf"}]`。只认 `http(s)` 地址；GitHub API 未登录时限流（60 次/小时），超限会提示稍后再试。

## 3. 界面

- 添加篇目页「从哪里来？」：三个入口「背诵库」「音频转文字」「网络目录」。
- 网络目录页：
  - 没有目录：说明卡片 +「添加第一个目录」。
  - 有目录：每行显示名称、地址，可删除；点进去浏览。
  - 浏览：面包屑 + 子目录文件夹 + PDF 文件（显示大小）；点 PDF 弹确认「下载并识别」，说明按页计费。
  - 下载中：顶部卡片显示文件名和百分比；下载完自动建 PDF 识别任务并打开任务详情。
- 添加目录弹窗：目录地址、显示名称（可不填）；先拉一次目录校验，成功后才保存。
- 提示文案：只添加你有权使用的目录；App 不内置教材，下载内容由第三方提供。

## 4. 数据

`LocalDatabaseSnapshot.remoteCatalogs: [RemoteCatalogSource]`，字段 `id/title/url/createdAt`；旧备份缺字段时为空。目录列表不持久化，每次进入时请求；下载的 PDF 复制到应用私有目录后交给 PDF 识别任务。

## 5. 下载

- Android：OkHttp 流式下载到 `files/pdf_imports/`，每 1% 更新进度；完成后建 `PdfImportTask(status=pending)`，启动队列并打开任务页。
- iOS：下载到临时文件后交给 `PdfImportQueue.enqueuePdf` 复制进应用目录并建任务。
- uni-app x：`uni.downloadFile` 下载到临时路径，再复制到 `USER_DATA_PATH/pdf_imports/`，建任务、启动队列并跳转任务页；Web 端刷新后临时文件会失效。
- 超过 100 MB 的 PDF 不下载（识别服务一次处理不了），提示换一份。
