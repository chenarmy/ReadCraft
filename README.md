# 读伴 ReadCraft（多端个人阅读训练与作业检查软件）

一款采用 **Arco Design + IconBox** 视觉风格打造的个人阅读训练与作业检查学习软件，当前仓库同时维护 **Android 原生（Kotlin + Jetpack Compose）**、**iOS 原生（SwiftUI）** 与 **uni-app x（`.uvue` + `.uts`）** 三端独立工程。所有文章、录音、批改记录与 API Key **100% 本地保存**。

---

## 多端同步维护规范（重要）

> **每次功能迭代、Bug 修复或逻辑调整，均需同步修改三份客户端代码**（`android-app/`、`ios-app/`、`uniapp-app/`），确保三端功能体验、AI 接口协议、以及本地 JSON 备份数据结构保持一致（涉及交互方案变更时同步更新 `prototype/index.html`）。

### 三端模块修改对照表

| 改动类型 | Android 原生 (`android-app/`) | iOS 原生 (`ios-app/`) | uni-app x (`uniapp-app/`) |
| --- | --- | --- | --- |
| **数据模型 / JSON 备份字段** | `app/src/main/java/com/readcraft/app/model/Models.kt` | `Sources/Models/Models.swift` | `types/models.uts` |
| **查错 / 分页 / 裁剪核心算法** | `domain/ReadingDiffEngine.kt`、`domain/PaginationEngine.kt`、`media/ImageCropHelper.kt` | `Sources/Domain/Engines.swift` | `utils/readingDiff.uts`、`utils/pagination.uts`、`utils/cropMath.uts`、`utils/jsonHelper.uts` |
| **AI 接口与模型路由** | `network/AiClient.kt` | `Sources/Services/AiClient.swift` | `services/aiClient.uts` |
| **本地存储与导入导出** | `data/LocalStoreRepository.kt` | `Sources/Services/LocalStore.swift` | `services/storage.uts` |
| **录音与音频处理** | `audio/WavRecorder.kt` | `Sources/Services/AudioTools.swift` | `pages/reading/practice.uvue`（原生录音 API） |
| **页面交互与主题组件** | `ui/screens/`、`ui/components/`、`ui/theme/ArcoTheme.kt` | `Sources/UI/` | `pages/`、`components/`、`uni.scss` |

### 提交前同步检查清单
- [ ] **Android**：确认 `android-app/` 已同步修改，并可运行 `gradle testDebugUnitTest` / `gradle assembleDebug`（CI 会自动执行）。
- [ ] **iOS**：确认 `ios-app/` 已同步修改，必要时同步 `project.yml` / `Info.plist`。
- [ ] **uni-app x**：确认 `uniapp-app/` 已同步修改，并运行 `cd uniapp-app && npm test` 通过所有算法与资源校验。
- [ ] **仅限单端改动**：若某次修改明确只针对某一端（如平台权限、原生录音适配），请在提交说明（Commit Message）中注明作用范围（如 `fix(android): ...`、`fix(ios): ...`、`fix(uniapp): ...`）。

---

## 核心功能

1. **拍照 / 文档录文与多页分页建档**
   - 支持拍照识文、相册选图、续拍多页。
   - 接入 **DeepSeek 专用 OCR**（`POST https://api.deepseek.com/v1/tools/ocr`，支持 `text_recognition` 普通文字提取与 `rich_layout_recognition` 富文本版面还原，按页返回不占对话上下文）及多模态视觉模型（`deepseek-flash` / 智谱 `glm-4.6v`）。
2. **沉浸式阅读训练与录音查错闭环**
   - 支持 **原文跟读 / 首字提示 / 全遮背诵 + 长按偷看原文**。
   - **长文自动分页训练**：以 OCR 原页为边界，页内再按自定义每页句数（默认 5 句/页）与朗读负荷上限（约 70 秒）自动切分；录音前显示本段预计朗读时长，超长录音在停顿处自动分段上传，适配 DeepSeek ASR 单段 120s 限制。调整每页句数或修改文章后，已有朗读进度与错句会按全局句序号自动重新归位。
   - **文章保存后可编辑**：可修改标题，逐段改字、调序、删除或新增段落，用于订正 OCR 识别错的字；原句被改写或删除的错句自动移除，进度按新内容重算。
   - 录制 16kHz 单声道 WAV 后直传 **DeepSeek 专用 ASR**（`POST https://api.deepseek.com/v1/tools/asr`），本地毫秒级中英文 LCS 逐字词比对，高亮标出 **读对 / 漏读 / 错读 / 多读**，支持录音回放与 AI 深度点评；转写失败或未识别到语音时保留录音，可直接重试转写。
   - **错句靶向复读验证**：自动提取错句队列，逐句重录验证，达标（默认 ≥95%）自动销项，全部清零即标记「已通关」并按本地艾宾浩斯周期提醒复习（首次通关 1 天后复习，到期复习通过后依次按 3 / 7 / 15 / 30 天推进，同日重复通关不改动计划，完成 30 天阶段后结束复习计划）。
3. **拍照检查作业 & 复习本**
   - 支持 **多模态视觉直批**（`deepseek-flash` / 智谱 `glm-4.6v`）与 **DeepSeek OCR + 推理模型批改**双通道。
   - 结构化分题解析 + 一键收藏至本地复习本（按学科筛选、标记已掌握）。
4. **全列表分页优化**
   - 文章库、长文章阅读页、错句验证列表、朗读历史轨迹、作业批改历史、单份作业题目解析、复习本均内置统一 `PaginationBar` 分页组件与触底加载更多。
5. **双大模型配置中心（DeepSeek & 智谱 GLM Coding Plan）**
   - 内置 **DeepSeek**（`https://api.deepseek.com`）与 **智谱 GLM Coding Plan**（`https://open.bigmodel.cn/api/coding/paas/v4`，可一键切换标准端点 `https://open.bigmodel.cn/api/paas/v4`）。
   - 支持分场景路由、一键测速、本地 JSON 备份与剪贴板恢复。

---

## 目录结构

```text
.
├── android-app/                      # Android 原生端（Kotlin + Jetpack Compose）
├── ios-app/                          # iOS 原生端（SwiftUI + XcodeGen）
├── uniapp-app/                       # uni-app x 跨端工程（可直接拖入 HBuilderX）
│   ├── manifest.json                 # uni-app x 配置与 Android 相机/录音权限
│   ├── pages.json                    # 4 TabBar 与页面路由
│   ├── uni.scss                      # Arco Design 色彩与圆角变量
│   ├── App.uvue / main.uts           # 应用入口
│   ├── components/
│   │   ├── ArcoIcon.uvue             # Arco IconBox 线性矢量图标组件
│   │   ├── ImageCropperModal.uvue    # 自由区域裁剪弹窗组件
│   │   └── PaginationBar.uvue        # 统一列表加载更多 & 多页切换分页组件
│   ├── pages/
│   │   ├── reading/                  # 阅读训练主页、拍照/多页OCR录文、训练台与复读验证
│   │   ├── homework/                 # 拍照检查作业与分题解析
│   │   ├── review/                   # 复习本（待复读错句 + 作业错题）
│   │   └── settings/                 # DeepSeek / 智谱 GLM Coding Plan 配置与备份
│   ├── services/
│   │   ├── aiClient.uts              # DeepSeek (ASR/OCR/Vision/Chat) & 智谱 GLM 客户端
│   │   └── storage.uts               # 100% 本地持久化与 JSON 导入导出
│   ├── utils/
│   │   ├── readingDiff.uts           # 中英文分词 + LCS 精确查错与错句提取
│   │   ├── pagination.uts            # 列表分页、长文分页与艾宾浩斯复习计算
│   │   ├── cropMath.uts              # 自由裁剪框约束与导出视口计算
│   │   └── jsonHelper.uts            # URL 规范化与容错 JSON 提取
│   ├── static/                       # Arco IconBox 140 个 SVG 图标 + 8 张 81×81 TabBar PNG
│   └── tests/run-tests.mjs           # 核心算法、分页逻辑与工程资源自动化校验
├── prototype/index.html              # Arco Design 风格可交互 HTML 移动原型
└── .github/workflows/ci-build.yml    # 多端 CI 校验与 APK / IPA 构建发布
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
  ```
- **浏览器预览 Arco Design 交互原型**：直接双击打开 `prototype/index.html`。

---

## 无服务器自动升级与 Android 固定签名配置

本应用无需自建后端服务器，每次推送 `v*` 标签后，GitHub Actions 会自动在 Release 附件中生成：
- `version.json`（三端 App 通过 `https://github.com/chenarmy/ReadCraft/releases/latest/download/version.json` 检查版本，走 CDN 无 API 限流，并在「模型设置」中支持自定义 GitHub 加速代理前缀）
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
