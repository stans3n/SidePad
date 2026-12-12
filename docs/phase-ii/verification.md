# Phase II 历史验收记录与复测步骤

本页保留旧版数据。当前最低版本为 macOS 26.0。新版脚本及结果见[布局与语言验收](../adaptive-layout/README.md)。

2026-12-12，Apple Silicon，macOS 26.7.3，Xcode 26.3，Swift 6.3.3。测试使用同一台已登录 Mac、Debug 构建、隔离偏好和合成数据。正式应用未用来打开个人库。没有把系统网络切换为离线，也没有读取任何真实 Notion 页面、运行付费探测或连接 MCP。

## 构建与测试

| 对象 | 结果 |
| --- | --- |
| [上阶段 main](baseline.md) `315ad67` | 两个应用构建、临时签名和严格校验通过。19 个测试套件，185 项通过，6.486 秒 |
| 本地功能分支 | 正式版和 V2 Demo 构建及 `codesign --verify --strict` 通过。26 个套件，251 项通过，10.448 秒。增加交接包待刷新和错误状态断言后复跑，251 项通过，10.819 秒 |
| 外部依赖 | 两个版本均跳过需要实际服务的 `syntheticScenariosUsingExistingConfiguration` 和 `liveCodexSyntheticParse`。这两项不包括在通过数中。Notion 使用内存模拟服务和 HTTP 请求/响应夹具 |
| 独立审查 | 安全与最终验收分别只读复核。已修正授权竞态、私密拖放、链接、过期状态、Today 导航、笔记详情、重复读取等问题。[发现和剩余风险](security.md) |

从仓库根目录在完整的 macOS 桌面会话中运行。沙盒限制可能阻断 WindowServer、OCR 或测试临时文件写入。

~~~sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
unset SIDEPAD_LIVE_CODEX SIDEPAD_LIVE_DEEPSEEK_V2 SIDEPAD_LIVE_DEEPSEEK
sh scripts/build-threads-app.sh
sh scripts/build-threads-app.sh --demo-v2
sh scripts/test.sh
sh scripts/phase-ii-probe.sh
~~~

本文当时使用的对比脚本将旧 main 基线归档和工作区源码复制到临时目录，加入原生探测入口。现在的[对比脚本](../../scripts/phase-ii-probe.sh) 改用 308186e 作为基线。两个演示包使用不同的随机标识、独立库和相同的 V2 项目，关闭提供商凭证状态查询。截取指定应用窗口，输出目录由脚本打印。第二次启动新版本的同一演示包，断言普通窗口、示例项目、任务、完成状态与正文恢复，且授权和待处理作业均为空。脚本不更改当前检出、系统外观或全局配置。普通构建不含探测代码。

初次在缺失的 `/private/tmp` 子目录启动时发现路径别名引起的假冲突，已在 ThreadStore 修正并加回归。正式对比在同一系统临时根下为两版预建空目录。自动保存测试曾依赖固定睡眠时间，在多套件并发占用主线程时提前读取，现限时等待真实的保存状态，再核对重开正文、文件权限和零网络调用。

## 性能采样

[基线记录](measurements/before.txt) · [Phase II 记录](measurements/after.txt) · [重开断言](measurements/reopen.txt)

| 操作 | `315ad67` | Phase II |
| --- | ---: | ---: |
| 新进程启动至示例面板首次 display 调用结束 | 870.7 ms | 876.9 ms |
| 热面板无动画显示，7 次中位数 | 11.82 ms | 14.03 ms |
| 项目面板闲置，进程 CPU / RSS | 0.147% / 92.8 MiB | 0.135% / 102.0 MiB |
| 隐藏后闲置，进程 CPU / RSS | 0.021% / 92.9 MiB | 0.024% / 102.4 MiB |
| 840 × 660 pt 普通窗口，进程 CPU / RSS | 无相同功能 | 0.012% / 139.4 MiB |
| 200 个项目、4,000 条任务，逐项计算进度时间线 | 277.0 ms | 304.9 ms |
| 20 次强制本地短正文写入 | 无相同功能 | 共 21.18 ms |
| Window → Edge → Window 往返，8 次中位数 | 无相同功能 | 72.51 ms |
| 5,000 行文档初始化 / 中部插入 100 个字符 | 无相同功能 | 212.46 ms / 434.15 ms |

- 主表前七项来自一次成对采样。未清除操作系统缓存，启动值包含启动器开销和示例数据准备。进程 CPU 用 `clock()` 与实际经过时间计算，每种状态约 3 秒。RSS 来自 `ps`，会保留之前访问过的界面。没有测量 GPU、能耗、长期泄漏和真正的断电冷启动。
- 隐藏时 RSS 增约 9.5 MiB。两种容器和同一编辑会话会保留以便继续操作。普通窗口在访问笔记后采样，不能据此把全部增量归给窗口本身。热显示中位数增加约 2.2 ms，两版单次区间有重叠。首次成功的独立复测也观察到更高的 RSS，未证明长期增长。
- 大集合是批量计算 200 个项目的摘要，无磁盘、网络和界面绘制。逐项目反复过滤整个任务集合有成本，正式界面只展开当前项目。两版使用相同的时间线计算路径，单次差异不足以确定原因。普通回到前台已改为只检查可见笔记。大规模已授权库的启动与唤醒仍需单独分析。
- 后两项来自最终一轮测试。窗口往返包含断言，关闭自定义动画且未等待下一帧。编辑器样本有 67,500 个 UTF-16 单元，最后一次只更新 116 个单元的样式。输入耗时不计磁盘与同步。详见 [编辑器](editor.md) 和 [窗口](windows.md) 的独立样本。
- 模拟服务中，绑定后连续编辑 40 次，只产生一次新的远端写入。随后 20 次连续返回只发起一次新读取。此用例检查合并与重新获取，未测真实 HTTP 往返或服务器吞吐量。

## 原生界面

| 页面 | main | Phase II |
| --- | --- | --- |
| Today · 浅色 | [400 pt](screenshots/before-today.png) | [400 pt](screenshots/after-today.png) |
| Today · 深色 | [400 pt](screenshots/before-today-dark.png) | [400 pt](screenshots/after-today-dark.png) · [280 pt](screenshots/after-narrow.png) |
| 项目 | [面板](screenshots/before-project.png) | [面板](screenshots/after-project.png) · [窗口](screenshots/after-project-window.png) |
| 普通窗口 | — | [浅色](screenshots/after-window-light.png) · [深色](screenshots/after-window-dark.png) · [小尺寸](screenshots/after-window-small.png) · [Inbox](screenshots/after-inbox.png) |

保留原侧栏、选中标记、任务行和项目时间线。新增正文后 Today 面板在这组样例中从 272 pt 增至 518 pt。280 pt 宽下让出余量计数位置，正文和工具栏仍可操作。小窗口使用滚动查看下方内容。设置页的默认宽度增至 620 pt，复查四个标签可见。其截图含临时目录，未放入仓库。截图拍摄后仅调整了检查点的链接策略和测试，截图中未展开检查点。

## 43 个验收场景

| 编号 | 结果与证据 |
| --- | --- |
| 1–3 | **本机通过，输入法部分验证**。原生进程按 Window 偏好重开。测试打开日记，以 AppKit 标记文本和提交事件混输中英文。真实系统候选窗待验 |
| 4–9 | **本机通过**。[DailyWindowAcceptanceTests](../../Tests/SidePadTests/DailyWindowAcceptanceTests.swift) 跨容器复用正文控件和撤销管理器，检查任务行、正文清单、六轮显隐和切换、焦点、选区、跨日期和重开 |
| 10–15 | **本机与模拟离线通过**。本地笔记没有映射、待办或模拟传输调用。新进程重开验证实际文件。未切断主机网络或模拟断电 |
| 16–21 | **模拟通过**。[DocumentLibraryTests](../../Tests/SidePadTests/DocumentLibraryTests.swift) 与 [NotionDocumentTests](../../Tests/SidePadTests/NotionDocumentTests.swift) 覆盖授权、请求正文、远端变更、返回刷新与编辑中暂缓。真实 Notion 内容和服务端转换待验 |
| 22–24 | **模拟通过**。离线恢复、限流、凭证改变、丢失响应、并发编辑、空页、截断、冲突保留与人工合并。无实际跨设备并发测试 |
| 25–30 | **本机与模拟通过**。私有任务和资源不进入载荷，检查继承、撤权、断开、日志错误映射、交接包默认内容和受限链接。实际 Keychain 操作与系统日志采集待验 |
| 31–34 | **部分验证**。[AgentWorkflowTests](../../Tests/SidePadTests/AgentWorkflowTests.swift) 验证映射保存、重开、移动、缺失和动作目标。仅核对准备传给系统的动作，未实际启动外部资源、浏览器、Terminal 或 SSH |
| 35–37 | **本机通过**。交接包在临时目录真实写入和重读，检查权限、内容范围、预览冻结与危险输入。未发送给外部 Agent |
| 38–39 | **本机抽样通过**。两种外观、两种模式、窄面板及小窗口见上方截图。显示器缩放组合和所有尺寸未穷举 |
| 40–42 | **本机与注入测试通过**。AppKit 按键、撤销、快速切换、焦点、重复显隐和注入 Reduce Motion。未切换用户系统偏好，实际 VoiceOver 和复杂 Spaces 场景待验 |
| 43 | **已比对**。使用同一基线和相同示例内容，核对侧栏、行距、折叠信息和正文展示。无逐像素保证 |

## 合并前手工复验

- [ ] 用隔离账户和测试库确认新安装进入 Window，旧版升级保留边缘习惯。连接两台不同缩放的显示器，切换 Spaces、全屏、睡眠、拔屏并检查窗口可见性。
- [ ] 用系统拼音在候选窗未确认时请求切换，提交后检查光标、滚动、撤销、焦点回到原应用。使用 VoiceOver、全键盘导航、系统 Reduce Motion 复测。把任务拖到正文和外部文本框，确认没有 UUID 或标题。
- [ ] 在隔离环境断网，输入本地文字，等保存成功后退出、重开、联网。核对没有新增映射。验证跨午夜、时区、历史日期和旧库备份恢复。另测低磁盘空间和异常退出。
- [ ] 按 [专用 Notion 沙盒清单](notion-api.md) 验证 Keychain、页级权限、远端往返、冲突、复杂块、撤权及桌面和浏览器回退。仅使用获准的合成页面。
- [ ] 用可信空目录、测试文档与应用逐项确认 Resume Workspace 真实打开的目标。移动文件后重选。按 [MCP 步骤](agent-workflow.md) 在获准的 Mac 和 Windows 环境分别核对读取工具、写入审批与页面更新。
- [ ] 在 macOS 14、15 和当前系统重复以上关键路径，测试大规模已授权库、持续闲置和多次唤醒后的内存。
