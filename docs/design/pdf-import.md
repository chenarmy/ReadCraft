# PDF 教材识别成课文（v1.5 设计）

## 1. 目标与边界

用户在「添加篇目 → 文档」里选一本教材 PDF，App 先把整本识别成文字，再自动拆成一篇篇课文，勾选后批量导入「我的篇目」/「我的文库」。

**版权边界**：ChinaTextbook 等仓库里的教材 PDF 是受版权保护的内容，不能打包进 App，也不能放进这个公开仓库。本功能只处理用户自己在本机选择的 PDF；识别结果只保存在本机。App 不提供、不传播教材内容。

## 2. 流程

```
添加篇目 → 文档 → 选 PDF
  → 建任务（pending）
  → 整本 OCR（ocr）
  → 每 10 页一块，文本模型拆分课文（splitting，x/y）
  → 合并课文（ready）
  → 勾选 → 导入选中（importing → done）
```

任务和进度写入本地数据库，退出 App / 被系统杀掉后下次启动继续；已经识别过文字（pages 非空）的任务重试时不再重复 OCR。

## 3. 数据

```
PdfImportLesson(
  id, title, author, text,
  startPage, endPage,          // 1-based；0 表示未知
  selected = true,
  importedArticleId = ""       // 非空表示已导入
)

PdfImportTask(
  id, fileName, filePath, tag,
  sourceUrl = "",             // v1.7：从网络目录下载时记下下载地址，目录里据此标记「已下载」；本机选的文件为空
  startAfterDownload = false, // v1.7：用户点的是「下载并识别」，下载完自动开始识别
  status,                     // downloading | downloaded | download_failed | pending | ocr | splitting | ready | importing | done | failed | cancelled
  progressCurrent, progressTotal, stageLabel, error,   // downloading 时 progressCurrent 是百分比（0..100）
  pageCount, pages,           // OCR 按页文字，保留用于重试
  lessons,
  createdAt, updatedAt
)
```

`LocalDatabaseSnapshot.pdfImports` 是新字段；旧备份没有它时按空数组处理。`sourceUrl` / `startAfterDownload` 是 v1.7 新增，旧数据缺这两个字段时按空串 / false 处理。从网络目录下载的任务从 `downloading` 起就有记录，下载这一步的规则见 `remote-catalog.md`。备份里会带上任务列表，但 `filePath` 是本机路径，换设备后文件不存在时任务会标记失败并提示重新选择。

## 4. 识别与拆分

1. **OCR**：整份 PDF 调 DeepSeek OCR `text_recognition`，按页返回文字（单文件 ≤100 MiB、≤1000 页、总时长 180 秒；超过限制直接提示用户拆分 PDF）。
2. **分块**：每 10 页一块（`chunkRanges`），块内页码用全局页码。
3. **拆分**：每块调文本模型（`routeText` 选路），提示词要求只输出 JSON 数组：
   `{"title","author","startPage","endPage","text"}`，忽略目录、单元导语、生字表、拼音、注释、插图说明、课后练习、页眉页脚、页码；同一篇跨页合并。
4. **容错**：解析时去掉 Markdown 代码块和前后说明；支持 `{"lessons":[...]}` 包装；过滤标题为空或正文少于 8 字的行；页码夹到 1..pageCount。
5. **合并**：按起始页排序，同一标题且页码相接/重叠的篇目拼成一篇，避免分块边界把一篇课文切成两段。
6. **失败**：OCR 没有文字、模型没有拆出课文、网络/识别服务失败都写入 `error`，用户可以「再试一次」。

## 5. 界面

### 5.1 添加篇目页

「PDF 识别任务」卡片：列出任务（最多 3 条），显示文件名和状态；进行中的任务有转圈。点任务进入详情。

### 5.2 识别课文页

- 顶部：标题「识别课文」+ 文件名；返回。
- 失败：错误说明 + 「再试一次」「删除记录」。
- 进行中：阶段文案 + 进度条；说明「可以离开这个页面，识别会继续；回来就能看到找到的课文。」
- ready：「找到 n 篇课文」「勾选要导入的篇目，可以一次导入多篇」；每篇一行：勾选框、标题、作者 · 页码 · 字数，点标题展开预览正文。
- 底部：开关「同时存入我的文库」（默认开）；按钮「导入选中的 n 篇」。
- done：「已导入 n 篇课文」；按钮「完成」。

状态文案统一为：等待识别 / 正在识别文字… / 正在拆分课文 x/y / 找到 n 篇课文 / 正在导入… / 已导入 n 篇 / 识别失败 / 已取消。

## 6. 导入

选中的每篇课文生成一篇 `ArticleItem`：

- `title` = 课文标题（去掉课号和书名号）
- `tag` = 任务标签（文件名解析，如「语文·一年级上册」）
- `sourceType` = `PDF 识别`
- `content` = 课文正文；有空行时按空行切成朗读段
- `lang` = 现有语言判断；`status` = `NEW`
- 开关打开时同时写入「我的文库」，之后可以反复导入

导入完成后把 `lesson.importedArticleId` 记上，任务置为 `done`。

## 7. 后台执行

| 端 | 做法 |
| --- | --- |
| Android | Application 级任务队列 + 前台服务通知（dataSync）；切到后台/锁屏继续，进程被杀后下次启动接着跑 |
| iOS | App 级队列；退到后台暂停，回前台继续；离开识别页任务仍继续 |
| uni-app x | 模块级队列；离开页面任务继续，App 回到前台/页面 onShow 时恢复；不做系统级后台 |

三端都保证：任务按顺序一次跑一个，避免同时上传多本教材把识别服务挤满。

## 8. 测试

- 纯逻辑：文件名→标签、分块、提示词页码、JSON 解析（代码块/包装/坏行/页码越界）、标题归一化、跨块合并、课文→文章、旧备份兼容。
- UI/集成：选 PDF 后任务出现、进度更新、失败重试保留 pages、勾选导入后文章与文库都在。
- 真机/模拟器：大 PDF 的上传时间、通知栏进度、切后台后续传。
