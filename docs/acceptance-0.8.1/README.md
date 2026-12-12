# SidePad 0.8.1（11）本机验收

2026 年 12 月 13 日 · macOS 26.7.3（25G342）· Apple Silicon · SwiftUI、AppKit、WebKit

本轮以 0.8.0（10）提交 `2315e27` 为起点。在改动前后分别执行 Release 的 `after` 探针，保留[旧版原始记录](checks/before.txt)和[新版原始记录](checks/after.txt)。原脚本的 `before` 固定指向更早的 `c56097a`，没有用来代表 0.8.0。[交互验收旧档](../interaction-0.8/README.md)保持原样。

[完整性能对照](performance.md) · [最终回归记录](checks/tests.txt) · [重启检查](checks/reopen.txt) · [打包与归档核验](checks/package.txt)

## 从截图看变化

收录 15 张旧版和 85 张新版截图，均来自独立演示应用的原生窗口。网站画面是由 WKWebView 加载的离线样例。点击链接查看原尺寸。

| 0.8.0（10） | 0.8.1（11） |
|---|---|
| ![旧版窄笔记](screenshots/before-today-small.png) | ![收起工具行后的笔记](screenshots/after-today-small.png) |
| ![旧版明天添加](screenshots/before-add-task.png) | ![当前日期作为默认目标](screenshots/after-add-task.png) |
| ![旧版网站表单](screenshots/before-add-website.png) | ![修正后的网址与名称](screenshots/after-valid-url.png) |

| 场景 | 0.8.0 | 0.8.1 |
|---|---|---|
| 普通窗口 900 × 720 | [日计划](screenshots/before-today.png) | [日计划](screenshots/after-today.png) |
| 540 × 440 | [窄笔记](screenshots/before-today-small.png) | [Aa 与正文](screenshots/after-today-small.png) |
| 中文深色 | [日计划](screenshots/before-today-zh-dark.png) | [日计划](screenshots/after-today-zh-dark.png) |
| 明天添加任务 | [旧表单](screenshots/before-add-task.png) | [带目标日期的表单](screenshots/after-add-task.png) |
| 添加网站 | [旧表单](screenshots/before-add-website.png) | [空白](screenshots/after-add-website.png) · [错误](screenshots/after-invalid-url.png) · [修正](screenshots/after-valid-url.png) |
| 无任务和全部完成 | [无任务](screenshots/before-no-tasks.png) | [无任务](screenshots/after-no-tasks.png) · [全部完成](screenshots/after-all-done.png) |
| 任务总览 | [任务](screenshots/before-tasks.png) | [任务](screenshots/after-tasks.png) |
| 项目首页 | [旧入口](screenshots/before-threads.png) | [项目](screenshots/after-threads.png) · [空项目](screenshots/after-projects-empty.png) |
| 窄窗项目 | [项目详情](screenshots/before-project-small.png) | [项目详情](screenshots/after-project-small.png) |
| 中文左贴边 | [窄栏](screenshots/before-edge-left-zh.png) | [窄栏](screenshots/after-edge-left-zh.png) · [明天](screenshots/after-edge-tomorrow.png) |
| 420 × 280 右贴边 | [36 pt 栏](screenshots/before-rail-right-minimal.png) | [36 pt 栏](screenshots/after-rail-right-minimal.png) · [滚动 16 个站点](screenshots/after-rail-many.png) |
| 内嵌设置 | [中文深色](screenshots/before-settings-inline-zh-dark.png) | [中文深色](screenshots/after-settings-inline-zh-dark.png) · [英文窄窗](screenshots/after-settings-inline-small.png) |
| 480 × 400 独立设置 | [英文](screenshots/before-settings-small.png) | [英文](screenshots/after-settings-small.png) · [简中](screenshots/after-settings-small-zh.png) |
| 普通窗网页 | [离线 A](screenshots/before-website.png) | [离线 A](screenshots/after-website.png) · [慢请求](screenshots/after-web-progress.png) |
| 贴边网页 | [离线 A](screenshots/before-website-edge.png) | [离线 A](screenshots/after-website-edge.png) · [浮动](screenshots/after-website-floating.png) |

另见[侧栏收起](screenshots/after-collapsed.png)、[左边缘浮出](screenshots/after-peek.png)、[点击项目收回](screenshots/after-project-hidden.png)、[完全隐藏后通过文件菜单创建](screenshots/after-file-add-task.png)及[跨年日期](screenshots/after-edge-next-year.png)。

## 分阶段结果

| 阶段 | 本地提交 | Swift Testing 通过 / 跳过 | 原生检查 |
|---|---|---|---|
| P0 | `82a68e4` | [269 / 2](checks/p0-tests.txt) | [交互](checks/p0-native.txt) · [重启](checks/p0-reopen.txt) · [偏好](checks/p0-performance.txt) |
| P1 | `0f29104` | [271 / 2](checks/p1-tests.txt) | [交互](checks/p1-native.txt) · [重启](checks/p1-reopen.txt) |
| P2 | `5340d9c` | [274 / 2](checks/p2-tests.txt) | [交互](checks/p2-native.txt) · [重启](checks/p2-reopen.txt) |
| 独立复查后 | `5294b49` | [275 / 2](checks/tests.txt) | [Release 交互](checks/after.txt) · [重启](checks/reopen.txt) · [两轮手势](performance.md) |

- **P0**　日计划捕获打开时的日历日，可改为今天、收件箱或自选日期。覆盖跨月、跨年、跨午夜和改期。任务统计先按范围筛选可执行任务，再决定是否显示已完成行。网址输入和编辑共用解析规则，空值禁用，失焦报错，修正即消失。表单结束后按窗口、页面、文档和选区恢复焦点。内容成功持久化后才发布。独立偏好缺失时继承 v4，覆盖坏数据、旧格式、外部修改和拒绝写入。
- **P1**　参照本机 ATD 的设置和窄栏，对齐系统字体、符号列、状态与点击区域。普通侧栏 192 / 0 pt，临时浮出不挤正文。贴边栏宽 36 / 40 / 44 pt，底部依次切换模式、添加和设置。滚动 16 个站点后添加按钮仍在 y=41。项目底栏按当前项目决定任务归属。设置分类横排，长标签优先获得宽度，空间不足时整组换行。页面模式下可从文件菜单用 ⌘N 和 ⌥⌘N 新建。
- **P2**　对同一段中英文、清单、链接与代码试读，正文采用系统正文 +1 pt，默认 14 pt、额外行距 3 pt。源码及代码使用等宽字体。编辑宽度不足 460 pt 时格式和源码收进 Aa。网页使用带 130 ms 延迟的 2 pt 真实进度线，保留离线提示与重试。原创图标由[可编辑的 AppKit 绘图源](../../scripts/render-brand.swift)生成，[图标资源](../../Brand/)随包安装。

## 独立复查

完成三个阶段后，按空数据、已有内容、窄窗、错误恢复、跨窗口转移重新检查。复查发现并处理以下问题。

- 在 280 pt 面板上，日期和翻日控件会挤掉剩余数。窄栏现在将状态放在日期下方。明天或跨年日期空间不足时使用短日期，读屏名称仍包含完整年月日和星期。
- 任务总览在调整无关偏好时仍反复分组和排序。现在复用分组结果，写入任务、移动日期或跨午夜后更新。超过 40 行时延迟创建屏外行。网站清单变化改为按 UUID 一次对照旧地址。
- 小图核查后将 1× 和 2× 模板显式装入同一 NSImage。打包自检检查 18 和 36 像素两档、1024 像素应用资源，以及移动后读取的实际路径。
- 补测方向键加 Return 只开一个表单。分别从任务输入框和笔记选区用 Esc、取消按钮结束两张表单，核对第一响应者、选区、滚动位置及撤销。另核对 420 × 280 贴边面板上的[任务](screenshots/after-edge-add-task.png)和[网站](screenshots/after-edge-add-website.png)表单。
- 核对 540 × 440、900 × 720、1280 × 850、全屏和两种分栏临界点。正文宽 679 / 680 / 681 pt 和带侧栏 871 / 872 / 873 pt 连续切换后，保留同一 NSTextView，中文选区仍可输入和撤销。检查[临界宽度](screenshots/after-split-boundary.png)、[宽笔记](screenshots/after-today-wide.png)、[高对比度与降低透明度](screenshots/after-edge-reduced-zh.png)。
- 项目页分别用空目录和已有项目检查。空项目中只突出一个新建操作，底部添加到收件箱。单元测试重读保存结果核对项目和收件箱的实际任务归属。
- 对同时使用 AppKit 的测试套件进行隔离。并发时多个 NSWindow 会争用同一进程的按键和布局时机。测试脚本现按顺序执行，日期切换单独核对数据日期、可见编辑器数量、正文和保存结果，保留原来的 3 秒超时和离线重启校验。生产窗口也改为使用当前工作区的输入法状态。
- 补测网站输入包含端口、内嵌 HTTPS 查询参数和不允许的 mailto 前缀。修复在原站点标识下更改 URL 时可能重用旧视图的问题。
- 切页采样后将列表任务行按实际内容、页面、语言和当天日期比较，避免仅因滑块或面板尺寸改变重建菜单。拖放目标仍单独更新。原生切页、拖动和缩放的计时与样本条件见[性能对照](performance.md)。

## 图标和本地交付

[系统解析的多尺寸图标](screenshots/after-icons.png) · [关于 SidePad](screenshots/after-about.png) · [菜单栏实际外观](screenshots/after-status-item.png) · [浅色模板](screenshots/after-status-light.png) · [深色模板](screenshots/after-status-dark.png)

主应用为 `.build/SidePad.app`，0.8.1（11），arm64，macOS 26 及以上。另提供本机 ZIP 包 `.build/SidePad-0.8.1-11-arm64.zip`。旧主包归档为 `.build/SidePad-Archives/20261213-064424-060939/0-SidePad.zip`，完整解压测试和原二进制哈希比对均通过。核对 .build 目录中只有一个 local.SidePad 主应用包，保留已有的独立演示和审查包。主包、两个压缩包与编译缓存留在本机，不纳入版本库。

实际查看访达列表小图与快速查看大图，青色底、白色纸页和橙色标签均正常显示。快速查看显示 0.8.1 和 12.7 MB。上方链接的图像来自原生测试窗口。新版用 NSWorkspace 解析演示应用的文件图标，以 16、32、64 和 250 pt 显示，另核对 NSRunningApplication 图标、常规窗口激活策略和 Dock 图块尺寸。浅色、深色由同一 NSStatusBarButton 覆盖外观，系统全局设置保持原样。

## 复现步骤

在已登录的 macOS 图形会话中从仓库根目录执行。原生探针运行期间需要让演示窗口保持前台。阶段记录和最终记录均保留在本目录。构建命令的最后一行会在确认原主包已退出后归档并替换。

```sh
unset SIDEPAD_LIVE_CODEX SIDEPAD_LIVE_DEEPSEEK SIDEPAD_LIVE_DEEPSEEK_V2
sh scripts/test.sh
SIDEPAD_PROBE_CONFIGURATION=release sh scripts/phase-ii-probe.sh after
sh scripts/build-threads-app.sh --verify-only
sh scripts/build-threads-app.sh
```

## 覆盖范围和剩余风险

- 所有写入性应用测试均使用演示包、临时目录、隔离偏好和合成样例。主包只执行资源自检。沿用 local.SidePad、v4 数据、原资料目录、钥匙串和默认网站数据存储。没有迁移或覆盖个人任务、笔记、项目、附件和账号配置。
- 真实 AppKit 文本编辑器通过 setMarkedText 模拟组字和候选提交，未接入物理输入法选词。检查控件辅助名称、选择状态、焦点和键盘行为，未进行真实 VoiceOver 朗读验证。降低透明度、提高对比度和减弱动态采用测试环境注入，未修改系统偏好。
- 网页使用非持久 WKWebView 和离线页面。未打开真实登录站点，未在外部浏览器实际跳转。Notion 使用模拟远端与 HTTP 样例。两项需主动开启的 AI 在线测试跳过，未向服务商发送数据。
- 本机单一 macOS 版本下测量。多显示器跨屏、真实系统内存告急、硬件逐帧数据和长时运行仍待核查。应用为本机 ad hoc 签名，未经 Developer ID 签名、公证或公开发布。
- 100 和 1,000 条任务的连续切页两轮结果方向不同。5,000 条任务的两轮切页、滑块和缩放均明显加快。跨站保留输入和历史增加了约 36.5 MiB 的 WebContent 常驻内存，见[样本条件及详细数据](performance.md)。
- 原生回归中，曾在笔记上按 Esc 后快速重入时未触发浮出。将测试中的退出、重新进入拆成两次事件，并检查 90 ms 时仍隐藏。最终一轮有一次停留中断，随后重试通过，见原始记录中的 Dwell interrupted。进入和离开延时仍为 160 / 280 ms。实际持续快速操作仍值得跟踪。
- 最后一次 Release 脚本生成的演示包从终端直接启动时，一度无法获取前台焦点，断言按预期中止。将同一已编译演示包放进新的隔离目录，改用新测试标识、重签并经系统激活后，完整运行前台检查和重启检查，未选择后台跳过模式。
- 菜单栏图标的截图来自原生按钮所在窗口的 contentView 缓存，系统没有提供该窗口的单独合成截图。Dock 界面读取超时，系统返回的运行中图标和 Dock 图块尺寸已核对，未取得 Dock 实景截图。

## 设计参考

以实际窗口和偏好数据为准。设计参考包括 [Apple 字体与层级](https://developer.apple.com/design/human-interface-guidelines/typography)、[侧栏](https://developer.apple.com/design/human-interface-guidelines/sidebars)、[应用图标](https://developer.apple.com/design/human-interface-guidelines/app-icons)、[Steve Schoger 的文字层级示例](https://twitter.com/steveschoger/status/870679289624092673)、[Rauno Freiberg 的交互细节](https://rauno.me/craft/interaction-design)及 [Emil Kowalski 关于高频操作动效的文章](https://emilkowal.ski/ui/you-dont-need-animations)。未修改设计对照 HTML。
