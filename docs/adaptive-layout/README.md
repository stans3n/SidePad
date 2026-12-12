# SidePad 自适应布局与语言验收

2026 年 12 月 12 日 · 本地分支 `feature/local-first-notion-workspace` · macOS 26.7.3（25G342）· Apple Silicon

[设置滑块逐帧对照](motion.md) · [构建、签名和最低版本](checks/packages.txt) · [测试原始输出](checks/tests.txt) · [原生窗口记录](checks/after.txt) · [重新启动](checks/reopen.txt)

## 设置里的液态玻璃滑块

[分类控件](../../Sources/SidePad/SettingsCategoryPicker.swift)按「通用、Notion、AI 速记、附件」排列。点击切换，按住横拖会看到玻璃滑块跟随指针，松开才切换内容，在控件外松开可取消。键盘聚焦后用左右方向键切换。窗口内和独立设置共用这个控件。

[原生分段样式](screenshots/intermediate-native.png)和[第一版蓝色滑块](screenshots/intermediate-prototype.png)是开发中间状态。第一版跨过相邻标签时，白字短暂落在浅灰背景上。最后采用单个系统 Liquid Glass 胶囊，标签在独立的固定文字层。滑块使用约 200 毫秒的平滑过渡，按下时轻微放大。开启减弱动态效果后直接到位，降低透明度时用实色。底层 NSSegmentedControl 保留四个分段、单选语义和键盘焦点。独立语言菜单在右上角，控件收窄后保留带当前值的地球图标。

[![中文设置内嵌在原窗口中](screenshots/after-settings-inline-zh-dark.png)](screenshots/after-settings-inline-zh-dark.png)

## 同一组数据下的前后对照

开始时分支工作区干净，HEAD 为 `308186e78ecb7a6909155ae9ca6078dd2c7a5c9e`。修改前已留存 [18 个场景的原始尺寸](checks/pre-edit.txt)。最终通过 [脚本](../../scripts/phase-ii-probe.sh) 重新从该提交归档编译，使用同一份 V2 演示数据和[原生探测入口](../../scripts/probes/WorkspaceProbe.swift)重拍两版，增补窄窗项目。两版都使用隔离的 HTML 和缓存。图标是本地测试图形。下表每个链接都指向系统按窗口截取的原始 PNG，尺寸单位为 pt。[旧版窗口日志](checks/before.txt)与[新版窗口日志](checks/after.txt)同时记录外框和内容尺寸。

| 任务页，900 × 720 | |
| --- | --- |
| Phase II · 旧版 | 自适应布局 · 新版 |
| [![旧版任务页](screenshots/before-tasks.png)](screenshots/before-tasks.png) | [![新版任务页](screenshots/after-tasks.png)](screenshots/after-tasks.png) |

| 场景 | Phase II | 当前 | 检查重点 |
| --- | --- | --- | --- |
| 任务 · 收件箱空 | [旧版](screenshots/before-tasks-empty-inbox.png) | [新版](screenshots/after-tasks-empty-inbox.png) | 两个加号和输入提示 |
| 任务 · 1280 × 850 | [旧版](screenshots/before-tasks-wide.png) | [新版](screenshots/after-tasks-wide.png) | 700 pt 内容宽度、行尾操作、已完成折叠与计数 |
| 今天 · 540 × 440 | [旧版](screenshots/before-today-small.png) | [新版](screenshots/after-today-small.png) | 侧栏暂时收起，任务和笔记上下排列 |
| 今天 · 900 × 720 | [旧版](screenshots/before-today.png) | [新版](screenshots/after-today.png) | 日期、任务与笔记并排 |
| 今天 · 1280 × 850 | [旧版](screenshots/before-today-wide.png) | [新版](screenshots/after-today-wide.png) | 宽屏编辑区域 |
| 项目首页 | [旧版](screenshots/before-threads.png) | [新版](screenshots/after-threads.png) | 置顶项目与导航 |
| 项目 · 540 × 440 | [旧版](screenshots/before-project-small.png) | [新版](screenshots/after-project-small.png) | 单页深入与返回 |
| 项目 · 900 × 720 | [旧版](screenshots/before-project.png) | [新版](screenshots/after-project.png) | 列表与选定项目同时可见 |
| 项目 · 1280 × 850 | [旧版](screenshots/before-project-wide.png) | [新版](screenshots/after-project-wide.png) | 树、项目内容与操作 |
| 网站 · 已载入 | [旧版](screenshots/before-website.png) | [新版](screenshots/after-website.png) | 网页复用与站点标识 |
| 网站 · 已休眠 | [旧版](screenshots/before-sleeping.png) | [新版](screenshots/after-sleeping.png) | 站点图标、选中背景、休眠月亮独立 |
| 从 Window 打开设置 | [旧独立窗口](screenshots/before-window-settings-separate.png) | [新内嵌页](screenshots/after-settings-inline.png) | 旧版只有独立设置，新版有侧栏和返回 |
| 面板独立设置 · 620 × 560 | [旧版](screenshots/before-settings.png) | [新版](screenshots/after-settings.png) | 窗口控件与语言菜单 |
| 面板独立设置 · 请求 480 × 400 | [旧版](screenshots/before-settings-small.png) | [新版](screenshots/after-settings-small.png) | 旧版外框实际 480 × 452，新版外框 480 × 400 |
| 左侧 Edge · 280 | [旧版](screenshots/before-edge-left.png) | [新版](screenshots/after-edge-left.png) | 紧凑笔记、两行任务 |
| 右侧 Edge · 400 | [旧版](screenshots/before-edge-right.png) | [新版](screenshots/after-edge-right.png) | 高度自适应与固定开关 |
| 面板任务 · 420 × 700 | [旧版](screenshots/before-edge-tasks.png) | [新版](screenshots/after-edge-tasks.png) | 面板行宽与操作 |
| 浮动 · 420 × 700 | [旧版](screenshots/before-floating.png) | [新版](screenshots/after-floating.png) | 脱离屏幕边缘后的紧凑布局 |

**仅新版提供的状态和补充检查**

- 侧栏在 [900 pt 展开](screenshots/after-tasks.png)、[手动收起](screenshots/after-collapsed.png)和[下次启动](screenshots/after-reopened.png)时使用同一设备偏好。展开宽 192 pt，窗口小于 702 pt 时暂时收至 82 pt。今天和项目的双栏判断以 680 pt 的可用正文宽度为门槛。Edge 的图标栏另记宽度。
- 中文界面包括[今天与选中文本](screenshots/after-today-zh-dark.png)、[任务](screenshots/after-tasks-zh-dark.png)、[项目](screenshots/after-project-zh-dark.png)和[切换语言后的原网页](screenshots/after-website-zh.png)。演示任务、项目标题、网址与笔记仍保留原文。
- 内嵌设置包括[宽窗](screenshots/after-settings-inline-wide.png)、[窄窗英文](screenshots/after-settings-inline-small.png)、[窄窗中文](screenshots/after-settings-inline-zh-small.png)、[中文 AI 速记](screenshots/after-settings-ai-zh.png)。独立设置包括[中文 480 × 400](screenshots/after-settings-small-zh.png)和[中文 620 × 560](screenshots/after-settings-zh.png)。
- Edge 补测包括[左 280 中文](screenshots/after-edge-left-zh.png)、[左 390](screenshots/after-edge-left-390.png)、[右 280](screenshots/after-edge-right-280.png)、[本地注入降低透明度](screenshots/after-edge-reduced-zh.png)。[像素抽查](checks/corners.txt)记录不同尺寸面板四角和中心的 alpha。

## 行为与数据边界

- **实机窗口**　⌃⌘S、⌘,、⌘[ 走菜单或窗口快捷键。标题空白命中拖动区域，双击确实改变窗口尺寸。进入原生全屏后请求切到 Edge，系统退出全屏后复用原宿主，主窗口隐藏。设置打开时从 AI 速记进入 Notion，再返回笔记，仍是同一个 NSTextView、选区、焦点和撤销管理器。从浮动设置切回主窗口保留同一个设置宿主及分类。第二个进程复用随机演示标识，确认语言、侧栏、图标、项目、任务与笔记恢复。两版演示均为零同步授权和零排队作业。
- **任务行**　原生菜单实测 36 × 36 pt。900 pt 窗口里两处输入框外框起点都是 252 pt。计入系统 2 pt 对齐内边距，文字与已有任务都从 254 pt 开始，图标中心在 232 pt。自动断言在 540、900、1280 pt 宽度下分别检查有内容、空白和有内容的行，容差 1 pt。菜单覆盖两端角点，选中「想法」后 Shift-Return 换行，Return 提交一次。计划日和截止日独立。
- **图标与网站**　[图标测试](../../Tests/SidePadTests/FaviconTests.swift)使用本地 SVG、PNG、ICO、损坏文件、模拟重定向后的最终 URL、失败重试与过期回包。绘制只读本地缓存。保留旧主机名缓存和上一个有效图标。主动打开或刷新才发起发现请求。[窗口测试](../../Tests/SidePadTests/AdaptiveWorkspaceTests.swift)用注入的请求计数器和非持久 WKWebView 检查布局、设置、切换、休眠、改主机及重新唤醒。计数针对注入路径。已加载网页自己的脚本仍可能自行联网。
- **编辑与切换**　[窗口回归](../../Tests/SidePadTests/WindowPresentationTests.swift)覆盖八次往返、反向动画、边缘唤出和自动隐藏。[日记验收](../../Tests/SidePadTests/DailyWindowAcceptanceTests.swift)用 TextKit 标记文本模拟拼音合成、提交中文、选择和撤销。另测编辑中改变宽度、非今天日期、滚动位置、项目草稿及设置反复转移。原生菜单、第一击能力、圆角裁切和尺寸通过 AppKit 与 Swift Testing 检查。
- **语言与同步**　[本地化代码](../../Sources/SidePad/Localization.swift)在显示边界读取[简体中文资源](../../Sources/SidePad/Resources/zh-Hans.json)。系统语言按偏好匹配，未匹配时回退英文。设备偏好与任务、授权及文档标识分离。离线状态用稳定代码，兼容旧英文记录。[离线重试测试](../../Tests/SidePadTests/DocumentLibraryTests.swift)在两种语言下重新解码并检查两种记录。Notion 用内存服务和 HTTP 夹具，演示禁用连接。未把任务行、项目历史、附件或其他文档加入同步。

## 构建与复测

使用 Xcode 26.3、SDK 26.2、Apple Swift 6.2.4 和 Swift 5 语言模式。正式版与 V2 Demo 的 Info.plist 最低版本及 Mach-O 的 LC_BUILD_VERSION minos 都是 26.0。两个临时签名通过严格校验。在隔离副本构建后移动两个应用并改名原 SwiftPM 构建目录。两次 `--verify-resources` 都从各自 Contents/Resources 下的资源包读出中文表和原 AI 提示词，验证入口在创建工作区之前退出。构建日志里的用户级缓存只读警告没有影响产物。

在有 WindowServer 的已登录 Mac 上，从单独的源码副本执行下列命令可避免覆盖运行中的应用。窗口脚本需在保留基线提交的仓库中执行，会另建两个临时目录，输出位置见首行。

~~~sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
unset SIDEPAD_LIVE_CODEX SIDEPAD_LIVE_DEEPSEEK SIDEPAD_LIVE_DEEPSEEK_V2
sh scripts/build-threads-app.sh
sh scripts/build-threads-app.sh --demo-v2
sh scripts/test.sh
sh scripts/phase-ii-probe.sh
~~~

对移动后的两个包分别验证，令 `app` 指向对应的 .app 路径。

~~~sh
codesign --verify --strict "$app"
plutil -extract LSMinimumSystemVersion raw -o - "$app/Contents/Info.plist"
xcrun vtool -show-build "$app/Contents/MacOS/SidePad"
"$app/Contents/MacOS/SidePad" --verify-resources
~~~

29 个套件共列出 262 项，实际通过 260 项，跳过 `syntheticScenariosUsingExistingConfiguration` 与 `liveCodexSyntheticParse`。没有 WindowServer 跳过。测试日志中的 Testing 库目标标识与实际运行系统分开记录，系统版本以 sw_vers 和原生进程报告为准。

## 参考与未覆盖项

交付输入只有文字，未找到三张参考图。检查了 [ATD v0.13.1](https://github.com/JUNERDD/Atd/releases/tag/v0.13.1) 的[原生窗口](https://github.com/JUNERDD/Atd/blob/v0.13.1/apps/macos/Sources/AIShell/Windows/SettingsWindowController.swift#L34-L65)、[标题区](https://github.com/JUNERDD/Atd/blob/v0.13.1/apps/desktop/src/features/settings/settings-content-header.tsx#L38-L71)、[语言菜单](https://github.com/JUNERDD/Atd/blob/v0.13.1/apps/desktop/src/features/settings/language-selector.tsx#L14-L37)与[紧凑样式](https://github.com/JUNERDD/Atd/blob/v0.13.1/apps/desktop/src/features/settings/settings.css#L305-L321)。本项目使用公开的 [AppKit 玻璃视图](https://developer.apple.com/documentation/appkit/nsglasseffectview)和 [SwiftUI Liquid Glass](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)。窗口脚本仅对演示进程设置外观和辅助功能输入。

只在 macOS 26.7.3 运行。**26.0 真机运行尚未验证**。未改系统输入源、外观或辅助功能偏好。真实中文候选窗、VoiceOver 朗读、物理多屏、外部服务和真实断网待单独验收。macOS 自带文件面板、文本服务、WebKit 默认菜单和部分系统错误说明可能沿用系统语言或需重新打开。已保存正文、历史快照、网站名称和页面内容保持原样。
