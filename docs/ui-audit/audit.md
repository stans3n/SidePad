# SidePad 基线审计 · 2026-12-12

检查基线为 main 上的 `dd069709`。开始时工作树干净，未发现 AGENTS.md。先用 git archive 导出独立副本，以原脚本完成基线构建与测试。另一个副本使用独立 Demo 偏好域、目录和原有 V2 示例数据，关闭网站图标请求与凭据查询，用原生窗口截图。没有启动实际用户库。文中的行号均指向基线。

## 应用边界与数据

- SwiftPM 可执行目标，最低 macOS 14。SidePadApp 启动菜单栏 accessory，PanelController 持有 NSPanel、NSHostingView、各 store 与单个 WebContent。EdgeTriggerMonitor 负责边缘检测、延时和外部点击。WindowGeometry 管理贴边、浮动、跨屏约束、Today 内容适高和独立工作区尺寸。PanelMaterial 在 macOS 26 使用 NSGlassEffectView，旧版本走带圆角 mask 的 NSVisualEffectView。
- 入口是 Today、Tasks、Threads 和收藏网站。Today 是 Tasks 的日期投影，Inbox、Completed 共享任务 UUID、排序和完成记录。WorkspaceStore 将任务、网站、显示偏好和几何信息一起编码到 SidePad.workspace.v4。ProjectPinsStore 按库路径记住最多两个固定项目。
- Threads 首页、项目树与详情共享 ThreadsCoordinator。ThreadStore 和 ThreadMarkdown 支持外部更改检测、历史保护和事务恢复。Notes 是项目上下文的 Markdown 字段。Checkpoint、任务活动和交接预览展示记录及资源，未找到独立日记、日历排期、任意 Markdown 编辑器、回滚整个项目或恢复其他 App 窗口的界面。ThreadOverviewViews 的旧 Journey/RecentActivity 组件没有调用方。
- CaptureComposerView 经 AttachmentStore、AISettingsStore、IntentValidator 和 ActionExecutor 进入确认流程。手动路径无需服务。既有 Sync 适配器与测试夹具没有连接 UI。审计不改登录、传输、远程同步、模型协议、Markdown schema 或项目库格式。
- 同时核对设置、右键状态栏菜单、网站控件和设置 popover、添加表单、任务详情与关联、进度历史和记录、上下文复制/导出、丢弃与退出确认、失败/未配置/加载、只读和空状态。下列截图仅代表实际采样的状态，其余基线结论来自源码和测试。

## 按优先级排序的观察

| 优先级 | 操作及可复现结果 | 基线原因 |
| --- | --- | --- |
| P0 | [最小窗口审阅](before/review-small.png)中操作列表完全消失，仍能点 Apply Changes。[常规宽度](before/review.png)也只能看见部分操作。 | Threads/ThreadsView.swift 196–234、453–510 在两个导航层、项目滚动区、模型输入、Manual 和提示间压缩第二个滚动区。IntentPlanPreviewView 对前后值再截断且混用 9/10 pt 字号。 |
| P1 | 从 All Projects 搜索、打开并返回，查询和位置丢失。新建后有机会继续显示项目树，实际上下文却已指向新项目。 | ThreadsView 244–275、448、520 分别改动 search、treeExpanded 与 selectedThreadID，Escape 还先清除隐藏的搜索词。 |
| P1 | 同时展开 Context 与 Resources 后编辑，可出现两个 Save，再打开 Next Step 会有第三个 ⌘S。清空旧笔记时编辑器立刻消失。 | ThreadDetailView 651–776 将保存控件放入各字段组，按草稿内容决定控件是否存在。CheckpointEditor 与 Capture 的 ⌘Return 也可竞争。 |
| P1 | 快速显隐会丢失最后一次请求。展开中测量 Today 或切页可改写目标，自动隐藏会打断弹出菜单和编辑。 | PanelController 42、219–244、529–545 对动画中的显隐直接 return，其他几何写入却不受约束。EdgeTriggerMonitor.tick 仅排除部分交互。 |
| P1 | 每个空闲任务行都先计算整个分区，再判断是否正在拖动。拖动原生窗口边缘同时反复编码任务快照。 | WorkspaceView.TaskDropTarget 735–740、PanelController 494–508、WorkspaceStore 150–169、252–288。ThreadsView 在任务折叠时仍为动画投影任务树。 |
| P1 | [Tasks](before/tasks.png) 顶栏空白，[Today](before/today.png) 只有大数字。[Projects](before/projects.png) 中图钉和当前位置使用相同底色。输入一半换页后丢失，Clear 无确认即删除带历史的任务。 | WorkspaceView.header、TaskEntryView、TaskSection 和 railButton 各自处理层级，任务输入仅有局部 State。菜单与右键动作写了两份。 |
| P2 | [详情](before/resume.png)有多个用途不同的加号，[小窗](before/minimum.png)离线输入占近半屏。[项目树](before/browser.png) 搜索没有自动聚焦，空结果缺少操作指引。 | ThreadsView 同时展示 Manual、模型选择、配置和多个创建入口。固定页头和 footer 叠加。projectBrowser 多次计算 rows。 |
| P2 | [设置](before/settings.png) 语言混用，延时滑块末端才表示无限，固定尺寸。网站加载失败只写日志，当前网站长标题与更多操作共用空间。 | SettingsView、AI/AISettingsView、SidePadApp.showSettings、WebContent.didFailProvisionalNavigation、WorkspaceView.header。 |
| P2 | [窄暗色](before/narrow-dark.png)与[宽暗色](before/wide-dark.png)的元数据和可操作行接近，禁用行仍有 hover。 | MemoryStyle 只覆盖 Threads。独立的 material、字号、圆角、按钮样式与选中语义分散在各工作区。 |

## 动效清单

原实现中，WorkspaceView 以 selection 的 id 重建整页并指定 180 ms opacity，rail 宽度和两处 drop 也各写 180 ms。ThreadsView 给整个容器叠加两组 250 ms spring，详情另有三组，含 checkpoint 顶部移动。MemoryDisclosure 与 ProjectHistoryView 重复 spring，MemoryRowButtonStyle 用 180 ms hover。输入框用 GeometryReader 测量每次换行并动画圆角和阴影。旧 Journey 有 3 pt 位移。ProgressTimelineView 即使正在看早期记录也滚到最新。PanelController 用 200 ms NSAnimationContext，预览和自定义拖动直接 setFrame。系统 sheet、popover 和菜单由 AppKit 管理。原代码部分读取 Reduce Motion，但没有覆盖中断、跨组件竞争和高频几何写入。
