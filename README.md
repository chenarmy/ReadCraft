# 读伴 ReadCraft（多端个人阅读训练与作业检查软件）

一款采用 **Arco Design + IconBox** 视觉风格打造的个人阅读训练与作业检查学习软件，当前仓库同时维护 **Android 原生（Kotlin + Jetpack Compose）**、**iOS 原生（SwiftUI）** 与 **uni-app x（`.uvue` + `.uts`）** 三端独立工程。所有文章、录音、批改记录与 API Key **100% 本地保存**。

---

## 多端同步维护规范（重要）

> **每次功能迭代、Bug 修复或逻辑调整，均需同步修改三份客户端代码**（`android-app/`、`ios-app/`、`uniapp-app/`），确保三端功能体验、AI 接口协议、以及本地 JSON 备份数据结构保持一致（涉及交互方案变更时同步更新 `prototype/index.html`）。

### 三端模块修改对照表

| 改动类型 | Android 原生 (`android-app/`) | iOS 原生 (`ios-app/`) | uni-app x (`uniapp-app/`) |
| --- | --- | --- | --- |
| **数据模型 / JSON 备份字段** | `app/src/main/java/com/readcraft/app/model/Models.kt` | `Sources/Models/Models.swift` | `types/models.uts` |
| **查错 / 分页 / 复习 / 今日任务算法** | `domain/ReadingDiffEngine.kt`、`domain/PaginationEngine.kt`、`domain/HomeAgenda.kt`、`media/ImageCropHelper.kt` | `Sources/Domain/Engines.swift`、`Sources/Domain/HomeAgenda.swift` | `utils/readingDiff.uts`、`utils/pagination.uts`、`utils/homeAgenda.uts`、`utils/recitationLibrary.uts`、`utils/wavChunker.uts`、`utils/cropMath.uts`、`utils/jsonHelper.uts` |
| **AI 接口与模型路由** | `network/AiClient.kt` | `Sources/Services/AiClient.swift` | `services/aiClient.uts` |
| **本地存储与导入导出** | `data/LocalStoreRepository.kt` | `Sources/Services/LocalStore.swift` | `services/storage.uts`、`services/appState.uts` |
| **背诵库数据包** | `app/src/main/assets/recitation_pack.json` | `Resources/recitation_pack.json` | `static/recitation/recitation_pack.json` |
| **录音与音频处理** | `audio/WavRecorder.kt`、`audio/AudioFileDecoder.kt`、`audio/TtsPronunciationPlayer.kt` | `Sources/Services/AudioTools.swift` | `services/audioRecorder.uts`、`services/audioImport.uts`、`utils/ttsPlayer.uts`、`utils/wavChunker.uts`、`pages/reading/practice.uvue` |
| **页面交互与主题组件** | `ui/screens/`、`ui/components/`、`ui/theme/ArcoTheme.kt` | `Sources/UI/` | `pages/`、`components/`、`uni.scss` |

> **三端功能已对齐（v1.4.0 起）**：Android、iOS、uni-app x 三端都具备首次引导、今日 / 作业检查 / 复习本三个页签、今日任务卡、朗读页两态（背诵态 / 结果态）与更多菜单、家长中心、背诵库、音频转文字、我的文库、文章编辑与复习计划。三端共用 `docs/design/v1.4-spec.md` 这一份交互、文案与计算规则契约（`HomeAgenda` / `maskedSentence` / `taskSubtitle` / 逐字对照保留标点等）。
> **已知平台差异**：uni-app x 的 App 端音频转文字目前只支持 WAV（压缩格式的 MediaExtractor/MediaCodec 解码在 `uniapp-app/services/audioImport.uts` 留有占位；网页端支持 mp3 / m4a 等压缩格式）；uni-app x 的真机路径读取与系统朗读监听仍需真机确认，Android / iOS 原生端无此限制。

### 提交前同步检查清单
- [ ] **Android**：确认 `android-app/` 已同步修改，并可运行 `gradle testDebugUnitTest` / `gradle assembleDebug`（CI 会自动执行）。
- [ ] **iOS**：确认 `ios-app/` 已同步修改，必要时同步 `project.yml` / `Info.plist`。
- [ ] **背诵库数据**：改动 `content/recitation/` 下的数据后，运行 `node tools/recitation/build-pack.mjs --upstream <data/poems.json>` 重新生成（会同步 Android / iOS / uni-app x 三份副本），再运行 `node tools/recitation/validate-pack.mjs`（CI 会自动执行，校验结构、篇目数量与三端副本逐字节一致）。
- [ ] **uni-app x**：确认 `uniapp-app/` 已同步修改，并运行 `cd uniapp-app && npm test` 通过所有算法与资源校验。
- [ ] **仅限单端改动**：若某次修改明确只针对某一端（如平台权限、原生录音适配），请在提交说明（Commit Message）中注明作用范围（如 `fix(android): ...`、`fix(ios): ...`、`fix(uniapp): ...`）。

---

## 核心功能

0. **v1.12 记住筛选条件和位置 + 倒序（三端，见 `docs/design/v1.8-interactions.md` 4.5 / 4.6）**
   - 「我的篇目」的筛选条件（状态 + 弹窗里的全部条件）一直保留：切换底部 Tab、进出朗读页、退出 App 再打开都不变，直到自己清除或重置；列表滚到哪儿也记着，回来（包括重启后）直接回到那一篇。只存在本机，不跟账号走。
   - 筛选弹窗「排序」下面多了「倒序」开关：把当前排序的结果整个倒过来（默认排序 + 倒序 = 最早添加的在前），算一个生效条件，摘要里写「倒序」。
   - 条件真的变了才回到最上面；打开弹窗看了看没改、点的就是当前状态标签，都留在原来的位置。
0. **v1.11 「我的篇目」筛选弹窗（三端，见 `docs/design/v1.8-interactions.md` 第 4 节）**
   - 篇目多的时候，点「我的篇目」右边的筛选图标打开弹窗，尽量用点选：状态、教材（多选）、语言、来源（多选）、只看（还有没读准的句子 / 练过的）、排序；搜索标题是唯一要打字的地方，可以不填。点「查看 N 篇」才生效。
   - 生效后状态标签下面显示一行筛选摘要，可一键清除；筛选图标上有小圆标写着条件个数；状态标签上的数字跟着条件走。
   - 任何条件变了都回到第 1 页并退出批量选择。
0. **v1.9 小改进（三端，见 `docs/design/v1.8-interactions.md` 第 3 节）**
   - **识别课文页「全选 / 全不选」**：从 PDF（包括网络目录下载的教材）拆出课文后，课文清单上方右侧可以一键全选或全不选还没导入的篇目；已经导入的不受影响，全勾上 / 一个都没勾时按钮变灰。
0. **v1.8 交互改进（三端，见 `docs/design/v1.8-interactions.md`）**
   - **朗读页左右滑动翻页**：背诵态和结果态都能在正文 / 结果区左右滑动切换段（跟手平移，松手停到相邻段，边界回弹不循环）；录音和识别进行中不响应滑动；换段时停掉正在播放的示范语音和朗读回放。段切换条固定在翻页区边上，不随页面滑走。
   - **「我的篇目」批量删除**：「我的篇目」标题行加「批量」；进入选择模式后每张卡片左侧出现复选框，底部操作栏「已选 N 篇 / 全选 / 删除 N 篇」，「全选」选当前筛选下的全部篇目，确认后逐篇删除（朗读记录和录音一起清掉）。切换筛选、返回、点「完成」退出选择模式。
   - **新 logo**：橙色底、白色打开的书和麦克风，替换三端图标（Android 各密度启动图标、iOS App 图标、uni-app x 网页图标）。
0. **v1.4「让孩子能独立用」体验改版（三端）**
   - **首次引导**：新安装（没有篇目、也没有作业记录）时用三屏讲清怎么用——读伴是什么、怎么配识别服务、从背诵库挑一篇试背；之后不再出现。全新安装不再塞示例文章。
   - **三个页签**：今日 / 作业检查 / 复习本。「模型设置」改名「家长中心」（今日右上角齿轮进入），默认只露 API Key 一个输入框，服务地址、模型名、备用服务（智谱）折叠在「高级设置」里。
   - **今日任务卡**：到期复习排最前，其次是没练完的，最后是今天已过关的；显示「今天复习一遍，大约几分钟」；全部完成会提醒「明天再来复习一遍，会记得更牢」。
   - **朗读页两态**：背诵态只留「听示范 / 录音大按钮 / 遮盖按钮」；结果态直接给结论卡、读错的地方（「听这句」「只练这句」「我读对了」）与可折叠的逐字对照。编辑文章、追加一段、逐字对照、朗读记录、归档、删除都收进右上角「更多」。
   - **遮盖三态**：看原文 → 全遮（浅色填空线，长度和原句大致相当）→ 首字提示 → 看原文，长按「按住偷看原文」。
   - **暖纸底 + 楷体诗文 + 荧光笔标注 + 朱砂橙主按钮**，去掉多余边框；三端各自按平台习惯实现，功能、文案与规则一致（契约见 `docs/design/v1.4-spec.md`）。
   - 同时修复：英文弯引号误判、朗读时屏幕常亮、正文字号记住、朗读记录可点开看当次结果、逐字对照保留原文标点与换行、本地数据后台写入不卡界面。
1. **拍照 / 文档录文与多页分页建档**
   - 支持拍照识文、相册选图、续拍多页。
   - 接入 **DeepSeek 专用 OCR**（`POST https://api.deepseek.com/v1/tools/ocr`，支持 `text_recognition` 普通文字提取与 `rich_layout_recognition` 富文本版面还原，按页返回不占对话上下文）及多模态视觉模型（`deepseek-flash` / 智谱 `glm-4.6v`）。
2. **沉浸式阅读训练与录音查错闭环**
   - 支持 **原文跟读 / 首字提示 / 全遮背诵 + 长按偷看原文**。
   - **长文自动分页训练**：以 OCR 原页为边界，页内再按自定义每页句数（默认 5 句/页）与朗读负荷上限（约 70 秒）自动切分；录音前显示本段预计朗读时长，超长录音在停顿处自动分段上传，适配 DeepSeek ASR 单段 120s 限制。调整每页句数或修改文章后，已有朗读进度与错句会按全局句序号自动重新归位。
   - **文章保存后可编辑**：可修改标题，逐段改字、调序、删除或新增段落，用于订正 OCR 识别错的字；原句被改写或删除的错句自动移除，进度按新内容重算。
   - 录制 16kHz 单声道 WAV 后直传 **DeepSeek 专用 ASR**（`POST https://api.deepseek.com/v1/tools/asr`），本地毫秒级中英文 LCS 逐字词比对，高亮标出 **读对 / 漏读 / 错读 / 多读**，支持录音回放与 AI 深度点评；转写失败或未识别到语音时保留录音，可直接重试转写。
   - **错句靶向复读验证**：自动提取错句队列，逐句重录验证，达标（默认 ≥95%）自动销项，全部清零即标记「已通关」并按本地艾宾浩斯周期提醒复习（首次通关 1 天后复习，到期复习通过后依次按 3 / 7 / 15 / 30 天推进，同日重复通关不改动计划，完成 30 天阶段后结束复习计划）。
3. **内置背诵库（三端；v1.4.0 起含现代散文、名著、作文范文，Android / iOS 自 v1.3.7）**
   - 添加篇目页「背诵库」：内置 **小学 / 初中 / 高中课标古诗文 313 篇、课外拓展名篇 887 篇**（合计 1200 篇古诗文）、**现代散文 13 篇**（鲁迅、朱自清、徐志摩、许地山、郑振铎）、**名著选读 15 篇**（《西游记》《三国演义》《红楼梦》《水浒传》《儒林外史》节选，以及鲁迅《孔乙己》《一件小事》《阿Q正传》《狂人日记》）、**作文范文 25 篇**（读伴原创：写人、记事、写景、状物、想象、日记、书信、读后感、议论），与 **英语名篇 44 篇**（基础 28 篇 / 进阶 16 篇，含 10 篇名著开场 / 节选，全部取自 Project Gutenberg）。
   - 按学段浏览，二级筛选：小学 / 初中按年级，高中、课外按册次或专题（课外拓展含诗经楚辞、汉魏六朝、唐诗、宋词、元曲、明清诗文、现代散文、名著选读、作文范文），英语按难度；支持按标题、作者、开头搜索（忽略标点与大小写）；每篇预览底部标注自己的来源；预览全文后一键导入为普通可编辑文章，标签自动取「学段·册次」。
   - 课标只要求背诵名句的 **89 篇文言文**可选「仅导入名句」或「导入全文」。
   - 诗歌导入后在朗读页按原诗行居中原样显示；超过「每段句数」的长诗节会均分成几段朗读。
4. **音频文件导入与我的文库（三端；uni-app x App 端目前仅支持 WAV）**
   - 添加篇目页「音频转文字」：导入 m4a / mp3 / wav / aac / amr / ogg 等音频（如教材配套音频），本地解码为 16kHz 单声道 WAV，按停顿自动分段上传 DeepSeek ASR，转写结果可逐段校对后保存为文章（单文件最长转写 30 分钟）。uni-app x 网页版可解码上述压缩格式，App 端目前只支持 WAV。
   - **我的文库**：保存文章时勾选「同时存入我的文库」，内容留在本机，可按教材、单元打标签，之后在添加篇目页的「我的文库」里反复导入或删除；随本地 JSON 备份一起导出。
   - 数据来源与版权边界见下文「背诵库数据来源与版权说明」。
5. **PDF 教材识别成课文（三端，v1.5.0 起；网络目录 v1.6.0；后台下载与已下载标记 v1.7.0）**
   - 添加篇目页「文档」选 PDF 后，不再整本塞进编辑框：先整本识别成文字，再按每 10 页分块让文本模型拆成一篇篇课文（自动去掉拼音、注释、插图说明、课后练习），勾选后批量导入「我的篇目」，可同时存入「我的文库」。
   - 「网络目录」：自己添加 GitHub 仓库目录或一个列出 PDF 的 JSON 索引，在 App 里逐级浏览，点一本教材「仅下载」或「下载并识别」。下载在后台进行，完成后自动标记「已下载」，之后点它不再下载，而是识别课文或查看结果；下载失败、识别失败、文件被系统清理掉，都能在原来的记录上重试，不用重新找文件。目录地址只保存在本机，App 不内置任何教材目录。
   - 识别任务在后台队列里按顺序执行，显示进度；Android 有前台服务通知，切到后台/锁屏继续，iOS / uni-app x 在 App 前台时继续；退出 App 后下次启动接着做，拆分失败重试不重复整本识别。
   - 版权边界：只处理用户自己在本机选择或从自己添加的目录下载的 PDF；ChinaTextbook 等仓库里的教材 PDF 不会、也不能打包进 App 或放进本仓库。界面提示「只添加你有权使用的目录；App 不内置教材，下载内容由第三方提供」。
   - 设计与规则见 `docs/design/pdf-import.md`、`docs/design/remote-catalog.md`。
6. **拍照检查作业 & 复习本**
   - 支持 **多模态视觉直批**（`deepseek-flash` / 智谱 `glm-4.6v`）与 **DeepSeek OCR + 推理模型批改**双通道。
   - 结构化分题解析 + 一键收藏至本地复习本（按学科筛选、标记已掌握）。
7. **全列表分页优化**
   - 文章库、长文章阅读页、错句验证列表、朗读历史轨迹、作业批改历史、单份作业题目解析、复习本均内置统一 `PaginationBar` 分页组件与触底加载更多。
8. **双大模型配置中心（DeepSeek & 智谱 GLM Coding Plan）**
   - 内置 **DeepSeek**（`https://api.deepseek.com`）与 **智谱 GLM Coding Plan**（`https://open.bigmodel.cn/api/coding/paas/v4`，可一键切换标准端点 `https://open.bigmodel.cn/api/paas/v4`）。
   - 支持分场景路由、一键测速、本地 JSON 备份与剪贴板恢复。

---

## 背诵库数据来源与版权说明

内置背诵库**只收录公有领域内容**，不包含任何受版权保护的教材课文（如外研社课本、Our World 等）。

| 内容 | 来源 | 许可 | 署名要求 |
| --- | --- | --- | --- |
| 中文古诗文 1200 篇 | [`diuci/chinese-language-k12`](https://github.com/diuci/chinese-language-k12)（`data/poems.json`，上游版本 2026.10.03，固定提交 `bbee98d`） | 诗文原文属公有领域；篇目编排与文本整理为 CC BY 4.0 | App 内标注「来源：chinese-language-k12 / 丢词大作战」 |
| 现代散文 13 篇、名著选读 15 篇 | [中文维基文库](https://zh.wikisource.org/)（逐篇记录页面、版本号、作者卒年与首发年，见 `content/recitation/modern/zh_extra.json`） | 公有领域：作者逝世满 50 年（均 ≤ 1958）且原作发表于 1930 年及以前（美国公有领域） | App 内逐篇标注「中文维基文库《篇名》（作者，年份；公有领域）」 |
| 作文范文 25 篇 | 读伴原创（`content/recitation/essays/essays.json`） | CC0 1.0（读伴原创，可自由使用） | App 内逐篇标注「读伴原创作文范文（CC0，可自由使用）」 |
| 英语名篇 44 篇 | [Project Gutenberg](https://www.gutenberg.org/) 电子书（诗歌、演讲、散文与《傲慢与偏见》《简·爱》《白鲸》《哈克贝利·费恩历险记》《小妇人》《绿山墙的安妮》《金银岛》《秘密花园》《绿野仙踪》《圣诞颂歌》《野性的呼唤》《福尔摩斯探案集》等名著开场 / 节选；逐篇来源编号见 `content/recitation/english/english.json`） | 公有领域（美国） | App 内逐篇标注「Project Gutenberg eBook #编号（公有领域）」 |

- **数据包**：`content/recitation/recitation_pack.json`（单文件，约 1.0 MB，每篇一行，带单篇 `source` 来源标注），构建时逐字节复制到 `android-app/app/src/main/assets/recitation_pack.json`、`ios-app/Resources/recitation_pack.json` 与 `uniapp-app/static/recitation/recitation_pack.json`，由 `tools/recitation/validate-pack.mjs` 在 CI 中校验三端副本一致。
- **文本约定**：段落 / 诗节之间空一行，诗节内的诗行用单个换行分隔；App 导入时按空行切成朗读段。
- **重建数据包**：`node tools/recitation/build-pack.mjs --upstream <path/to/data/poems.json>`（脚本会校验上游文件 sha256 与 `content/recitation/upstream.lock.json` 一致，并逐条核验现代文的作者卒年 / 首发年与作文的 CC0 许可，拒绝混入非公有领域篇目）。英语篇目清单在 `content/recitation/english/english.json`，每条都记录来源电子书编号。
- **教材内容怎么办**：受版权保护的课文不会、也不应随 App 分发（本仓库为公开仓库）。个人学习使用时，可在 App 内用「拍照识别」或「音频转文字」把自己手里的教材转成文字，存入只保存在本机的「我的文库」反复练习——App 只提供工具，不提供、不传播教材内容。

---

## 目录结构

```text
.
├── android-app/                      # Android 原生端（Kotlin + Jetpack Compose）
├── ios-app/                          # iOS 原生端（SwiftUI + XcodeGen）
│   └── Resources/recitation_pack.json # 内置背诵库数据包（由构建脚本从 content/ 复制）
├── content/recitation/               # 背诵库数据源与数据包（与客户端无关）
│   ├── upstream.lock.json            # 上游数据集固定提交与 sha256
│   ├── modern/zh_extra.json          # 现代散文与名著选读（维基文库公有领域文本，含作者卒年/首发年/版本号）
│   ├── essays/essays.json            # 读伴原创作文范文（CC0）
│   ├── english/english.json          # 英语名篇清单与 Project Gutenberg 来源编号
│   └── recitation_pack.json          # 打包后的数据包（唯一源文件，三端副本须与之一致）
├── docs/
│   ├── PRD-ReadCraft.md              # v1.4 产品需求与两次评估附录
│   └── design/
│       ├── v1.4-spec.md              # 三端共享的 v1.4 交互、文案与计算规则契约
│       ├── pdf-import.md             # PDF 教材识别成课文的设计与规则
│       ├── remote-catalog.md         # 网络目录（GitHub 目录 / JSON 索引）的设计与规则
│       └── readcraft-redesign-mock.html # v1.4 三屏示意稿
├── tools/
│   ├── recitation/                   # 数据包构建与校验脚本
│   │   ├── build-pack.mjs            # 读取上游数据集 + 英语清单，生成并复制数据包到三端
│   │   └── validate-pack.mjs         # 校验结构、篇目数量、公有领域守卫与三端副本一致性
│   └── ui-check/                     # Android 模拟器自动截图检查（种子数据与走查脚本）
├── uniapp-app/                       # uni-app x 跨端工程（可直接拖入 HBuilderX）
│   ├── manifest.json                 # uni-app x 配置与 Android 相机/录音权限
│   ├── pages.json                    # 3 个 Tab（今日 / 作业检查 / 复习本）与页面路由
│   ├── uni.scss                      # 暖纸底、朱砂橙等设计变量
│   ├── App.uvue / main.uts           # 应用入口
│   ├── components/
│   │   ├── ArcoIcon.uvue             # Arco IconBox 线性矢量图标组件
│   │   ├── AppButton.uvue            # 统一按钮（朱砂橙实心 / 浅橙 / 描边）
│   │   ├── AppNavBar.uvue            # 自定义导航栏（返回、标题、副标题、右侧插槽）
│   │   ├── SegmentSwitcher.uvue      # 分段切换 / 步进器
│   │   ├── ImageCropperModal.uvue    # 自由区域裁剪弹窗组件
│   │   └── PaginationBar.uvue        # 统一列表加载更多 & 多页切换分页组件
│   ├── pages/
│   │   ├── onboarding/               # 首次引导（三屏：读伴是什么 / 配识别服务 / 选一篇试背）
│   │   ├── reading/                  # 今日页、朗读页（背诵态/结果态）、添加篇目、背诵库、编辑文章
│   │   ├── homework/                 # 拍照检查作业与分题解析
│   │   ├── review/                   # 复习本（还要练的句子 + 作业错题）
│   │   └── settings/                 # 家长中心（识别服务、示范读音、阅读设置与备份）
│   ├── services/
│   │   ├── aiClient.uts              # DeepSeek (ASR/OCR/Vision/Chat/TTS) & 智谱 GLM 客户端
│   │   ├── appState.uts              # 全局状态（当前文章、引导完成等）
│   │   ├── audioRecorder.uts         # 16kHz 单声道 WAV 录音
│   │   ├── audioImport.uts           # 音频导入解码（Web 端压缩格式；App 端 WAV）
│   │   ├── recitationPack.uts        # 背诵库数据包读取
│   │   └── storage.uts               # 100% 本地持久化与 JSON 导入导出
│   ├── utils/
│   │   ├── readingDiff.uts           # 中英文分词 + LCS 精确查错、逐字对照保留标点
│   │   ├── homeAgenda.uts            # 今日任务、结论卡、遮盖三态、是不是诗
│   │   ├── recitationLibrary.uts     # 背诵库搜索、筛选、导入分段
│   │   ├── wavChunker.uts            # WAV 解析、按停顿分段与重采样
│   │   ├── ttsPlayer.uts             # 示范读音（真人语音 / 系统朗读回退）
│   │   ├── pagination.uts            # 列表分页、长文分页与艾宾浩斯复习计算
│   │   ├── cropMath.uts              # 自由裁剪框约束与导出视口计算
│   │   └── jsonHelper.uts            # URL 规范化与容错 JSON 提取
│   ├── static/                       # 配色 SVG 图标、TabBar PNG、背诵库数据包副本
│   └── tests/run-tests.mjs           # 算法、存储、数据包与工程资源自动化校验
├── prototype/index.html              # Arco Design 风格可交互 HTML 移动原型
└── .github/workflows/
    ├── ci-build.yml                  # 多端 CI 校验与 APK / IPA 构建发布
    └── android-screens.yml           # 分支上的 Android 模拟器自动截图检查
```

---

## 零本地 Android SDK 打包 APK 指南

### 方式一：HBuilderX 云打包（最简推荐，免装 Android SDK）
1. 下载绿色免安装版 **HBuilderX**（含 uni-app x 插件）。
2. 将 `uniapp-app/` 目录直接拖入 HBuilderX 打开。
3. 点击顶部菜单 **「发行 → 原生App-云打包」**，选择 Android（可使用 DCloud 公共测试证书或自有证书），等待 2–3 分钟即可直接下载 `.apk` 安装到手机。

### 方式二：GitHub Actions 自动化验证与打包
1. 将本仓库推送到 GitHub：
   ```bash
   git init
   git add .
   git commit -m "feat: initial ReadCraft uni-app x app"
   git branch -M main
   git remote add origin <你的仓库地址>
   git push -u origin main
   ```
2. 每次推送会自动运行 `.github/workflows/ci-build.yml` 中的算法、分页与资源完整性测试。
3. 如需完全脱离 HBuilderX 云打包，在 HBuilderX 中导出一次「本地打包 App 资源」放入仓库 `android-shell/`（附带 DCloud Android 离线 SDK 壳工程），推送后 `build-android-offline-apk` Job 即可在 GitHub 云端自动产出 `.apk` Artifact。

---

## 本地运行单元测试与原型预览

- **运行自动化测试**：
  ```bash
  cd uniapp-app
  npm test
  cd ..
  node tools/recitation/validate-pack.mjs
  ```
- **浏览器预览 Arco Design 交互原型**：直接双击打开 `prototype/index.html`。

---

## 无服务器自动升级与 Android 固定签名配置

本应用无需自建后端服务器，每次推送 `v*` 标签后，GitHub Actions 会自动在 Release 附件中生成：
- `version.json`（三端 App 通过 `https://github.com/chenarmy/ReadCraft/releases/latest/download/version.json` 检查版本，走 CDN 无 API 限流，并在「家长中心」中支持自定义 GitHub 加速代理前缀）
- `altstore-source.json`（iOS 用户可在 **AltStore / SideStore** 中添加 `https://github.com/chenarmy/ReadCraft/releases/latest/download/altstore-source.json` 实现一键更新与自动续签）

iOS 的 IPA 为未签名自签包，使用 `ditto` 归档并已裁剪调试符号，可导入 AltStore / SideStore / TrollStore / Sideloadly / 爱思助手 / 全能签 / 轻松签等工具自签。若签名工具提示「未得到可用的浅层主包(Payload/*.app/Info.plist)」，说明下载到的文件不完整，请在「文件」中核对大小与 Release 附件一致后重新下载。

### 配置 Android 固定签名（推荐，支持覆盖升级保留本地数据）
若未配置固定签名，CI 默认回退生成 Debug 包（每次云端签名不同，覆盖安装时会提示签名不一致）。按以下步骤一次性配置固定签名后，即可在 Android 端直接应用内下载覆盖升级、完整保留本地文章与 API Key：

1. 本机生成一份 `.jks` 签名证书（仅需执行一次，请妥善保管密码与文件）：
   ```bash
   keytool -genkeypair -v -keystore readcraft-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias readcraft
   ```
2. 将 `readcraft-release.jks` 转为 Base64 字符串（PowerShell）：
   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("readcraft-release.jks")) | Set-Clipboard
   ```
3. 打开 GitHub 仓库 **Settings → Secrets and variables → Actions → New repository secret**，添加以下 4 个 Secret：
   - `ANDROID_KEYSTORE_BASE64`：上一步复制的 Base64 内容
   - `ANDROID_KEYSTORE_PASSWORD`：keystore 密码
   - `ANDROID_KEY_ALIAS`：`readcraft`
   - `ANDROID_KEY_PASSWORD`：key 密码
4. 下次推送 `v*` 标签时，CI 会自动检测到 Secret 并产出固定签名的 Release APK。
