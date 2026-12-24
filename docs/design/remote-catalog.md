# 网络目录（v1.6 设计，v1.7 加入后台下载与已下载标记）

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
  - 浏览：面包屑 + 子目录文件夹 + PDF 文件（显示大小）。没下载过的 PDF 右侧是「下载」，点它弹「下载教材」：「仅下载」，或「下载并识别」（下载完自动开始识别；没填 API Key 时提示「请先在「家长中心」里填好识别服务的 API Key，再下载识别。」，仍可选「仅下载」）。识别文字按页计费的说明放在这里。
  - 标记是自动的：右侧「下载中 45%」（已经开始收数据但算不出百分比时是「下载中…」；等着自动重试时是「等待下载」）→ 下载完成变绿色「已下载」→ 之后识别的每一步都一直显示「已下载」；下载失败是红色「下载失败」。第二行显示大小和当前这一步的说明（「已下载，还没有识别课文」「正在识别文字…」「找到 28 篇课文」「识别失败」「下载失败的原因」）。面包屑那一行右侧显示「已下载 3/12」。
  - 点「已下载」的项不再下载，按所处的一步给出操作：
    | 这一步 | 弹窗标题 | 操作 |
    | --- | --- | --- |
    | 已下载、还没识别 | 已经下载过 | 「识别课文」 |
    | 识别中 | 正在识别 | 「查看」 |
    | 已识别（找到课文 / 已导入） | 已经识别过 | 「查看」 |
    | 识别失败 | 识别没有完成 | 「重试识别」（用本机的 PDF，不重新下载） |
    | 下载失败 | 下载没有完成 | 「重试下载」「删除」 |
    | 识别失败且 PDF 不在了 | PDF 文件不在了 | 「重新下载」（下完自动接着识别）「删除」 |
    | 正在下载 | 正在下载 | 「查看」 |
    都有「取消」。
  - 识别队列写入的原因有的自带「识别没有完成：」（网络、识别服务出错），有的不带（没找到课文、没填 API Key、文件不在了）。目录弹窗里用 `recognizeFailureDetail` 补成完整说法；任务详情页的标题已经是这句话，用 `recognizeFailureReason` 把原因里自带的去掉，不重复两遍。
  - 下载在后台进行，可以离开页面、切到后台。选了「下载并识别」且页面在前台时，下载完自动打开任务详情。
- 添加篇目页的「PDF 识别任务」卡片和任务详情页能看到同样的几步：「正在下载 45%」「已下载，还没有识别课文」；任务详情页里，已下载的有「识别课文」和「删除」，下载失败的有「重试下载」和「删除记录」，识别失败且文件不在了的是「重新下载」。
- 添加目录弹窗：目录地址、显示名称（可不填）；先拉一次目录校验，成功后才保存。
- 提示文案：只添加你有权使用的目录；App 不内置教材，下载内容由第三方提供。

## 4. 数据

`LocalDatabaseSnapshot.remoteCatalogs: [RemoteCatalogSource]`，字段 `id/title/url/createdAt`；旧备份缺字段时为空。目录列表不持久化，每次进入时请求。

`PdfImportTask` 从下载一开始就有记录，一份 PDF 一条：

```
sourceUrl = "",            // v1.7：下载地址 item.url；本机选的文件、v1.6.1 及更早建的任务为空
startAfterDownload = false // v1.7：用户点的是「下载并识别」，下载完自动开始识别
status: downloading → downloaded → pending → ocr → splitting → ready → importing → done
        ↘ download_failed
        识别失败：failed
```

- `downloading`：`progressCurrent` 是百分比（0..100），`progressTotal` = 100。PDF 还没下完时写在 `<filePath>.part`，下完改名为 `filePath`。
- `downloaded`：下载成功，标记「已下载」，等用户点「识别课文」（或等 App 回到前台后由识别队列接着跑）。
- 旧数据缺 `sourceUrl` / `startAfterDownload` 时按空串 / false 处理。

## 5. 下载（后台进行）

可以同时下载多份，各自显示进度。每端都在页面之外跑，离开页面不影响。

- Android：Application 级作用域里用 OkHttp 流式下载到 `files/pdf_imports/<taskId>.pdf`；下载期间开前台服务（通知栏显示「正在下载《文件名》 45%」），切后台、锁屏都继续。进程被杀后下次启动自动接着下载（从头下）。
- iOS：后台 `URLSession`（background configuration，固定 identifier）。App 退到后台或被挂起后由系统继续下载，完成后系统唤醒 App，把文件移进 `Application Support/pdf_imports/<taskId>.pdf`（沿用 iOS 原有的保存位置）并标记「已下载」。用户手动划掉 App 时下载会停，下次启动自动重新下载。断网时系统会等网络恢复（开了 `waitsForConnectivity`，一份文件最多 30 分钟），Android 则是重试完就判失败。
- uni-app x：`uni.downloadFile` 到临时文件，再复制到 `USER_DATA_PATH/pdf_imports/<taskId>.pdf`（先写 `.part`、核对大小后再改名）。App 进程存活时切后台继续；进程被杀、网页端标签页被浏览器丢弃时中断，下次启动自动重新下载；Web 端刷新后文件本身也会失效（记录仍是「已下载」，点「识别课文」会提示文件不在了，可「重新下载」）。没有前台服务可用。
- 超过 100 MB 的 PDF 不下载（识别服务一次处理不了）：目录里已知大小的当场拒绝；下载前看 `Content-Length`，下载后再核对实际大小。

## 6. 规则（三端一致）

判断规则都在 `RemoteCatalogEngine` 里（Android 为准，iOS / uni-app x 逐条对应，测试断言相同）。

### 6.1 同一份文件 `isSameRemoteFile(a, b)`

- 两个都是 `raw.githubusercontent.com/owner/repo/<ref>/<path>`：仓库相同（owner、repo 不分大小写）且路径相同。路径逐段百分号解码后比较；`ref` 是 40 位提交号时去掉（目录页面给的下载地址按提交号固定，仓库一更新提交号就变）；只有一边去掉了提交号时，另一边的第一段是分支名，也去掉再比。
- 其他地址：去掉 `#` 后面的部分后完全相同才算同一个；任一为空则不是。

### 6.2 一项对应的任务 `findItemTask(tasks, item)`

按这个顺序找，取第一条（列表里新的在前）：

1. `task.sourceUrl` 非空，且与 `item.url` 是同一份文件；
2. `task.sourceUrl` 为空且 `task.fileName == item.name`（v1.6.1 及更早建的任务，或从本机选的同名文件）。

同一份 PDF 重新下载、重试都复用这一条记录，不另建。

### 6.3 一项的状态 `itemState(task, fileExists)`

`fileExists` = 任务的 `filePath` 存在且大小大于 0。

| 状态 | 条件 | 右侧标记 |
| --- | --- | --- |
| `NOT_DOWNLOADED` | 没有对应任务 | 「下载」 |
| `DOWNLOADING` | `downloading` | 「下载中 45%」/「等待下载」 |
| `DOWNLOADED` | `downloaded` | 「已下载」 |
| `RECOGNIZING` | `pending` / `ocr` / `splitting` / `importing` | 「已下载」 |
| `RECOGNIZED` | `ready` / `done` | 「已下载」 |
| `RECOGNIZE_FAILED` | `failed`，PDF 还在（或没有下载地址，是本机选的文件） | 「已下载」 |
| `FILE_MISSING` | `failed`，PDF 不在了，且有下载地址 | 「需重新下载」 |
| `DOWNLOAD_FAILED` | `download_failed` | 「下载失败」 |

「已下载 N/M」数的是 `DOWNLOADED` / `RECOGNIZING` / `RECOGNIZED` / `RECOGNIZE_FAILED`。

### 6.4 每一步的容错

1. **记录先落地**：开始下载前先写一条 `downloading` 的任务（带下载地址、保存路径、是否下载后自动识别），之后哪一步中断都有据可查，不会留下没人认领的半截文件。
2. **下载失败**：网络错误、超时、5xx、429 自动重试，最多再试 2 次；4xx、空文件、超过 100 MB 不重试。重试仍失败 → `download_failed`，`error` 写给家长看的原因，删掉没下完的文件。用户可以「重试下载」或「删除」。
3. **中途被杀**：App 启动时检查 `downloading` 的任务——目标文件已经完整存在就直接当作下载成功；否则自动重新下载。
4. **下载完成**：先标记 `downloaded`。`startAfterDownload` 为 true 时紧接着进入 `pending`，由识别队列接着跑（iOS / uni-app x 的识别队列回到前台后开始）。
5. **开始识别**：没填 API Key 时提示去家长中心填写，记录停在 `downloaded`，PDF 一直在，填好后随时能开始。
6. **识别失败**：`failed` + 原因。「重试识别」复用本机 PDF，已经识别过文字的直接从拆课文接着做，不重新下载、不重新识别整本。PDF 不在了就「重新下载」，下完自动接着识别。
7. **删除**：没在识别中的记录随时可以删，连同本机文件；下载途中删除会停止下载。
