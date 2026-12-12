# SidePad Phase II 交付说明

以下内容记录 Phase II 交付时的状态。当前版本要求 macOS 26.0 及以上，参见 [0.8 交互与升级验收](../interaction-0.8/README.md) 和 [0.7 布局对比](../adaptive-layout/README.md)。

**上阶段已集成到 main**，提交 `315ad672001cd529a19502a620abb4d6bcf70c83`，推送后已核对远端。**Phase II 仅保存在本地 `feature/local-first-notion-workspace`**，未推送或合并。其他分支没有参与集成。

[上阶段改动与集成记录](baseline.md) · [43 项验收、性能与截图](verification.md) · [安全审查](security.md)

## 先试本地功能

在包含此分支的仓库根目录运行 `sh scripts/build-threads-app.sh --demo-v2`，再打开 `.build/SidePad Threads V2 Demo.app`。演示库使用独立数据，禁用 Notion 连接。演示项目已经预置，截图里的双语日记由对比脚本输入。常规版使用 `sh scripts/build-threads-app.sh`，启动 `.build/SidePad.app`。在真实库首次升级前建议保存一份匹配的原始应用偏好和 Application Support 备份。

1. 点 **Today**，在上方添加任务，在 **Notes** 写中英文计划。正文复选框用鼠标或 ⇧⌘X 切换。用日期箭头、日历或 ⌥⌘← / → 浏览其他日期。
2. 用 ⌥⌘E 展开或贴边。点击菜单栏图标隐藏和恢复。日期、正文、选区和草稿由同一会话维护。通过任务菜单改期，在 **Tasks** 检查其他日期和 Inbox。
3. 在 **Threads** 打开项目，试用 **Project Notebook**、**Resume Workspace** 和 **Agent Handoff**。导出前可以逐项检查内容。Terminal 路径只在 Finder 定位，SSH 只保留引用。
4. 需要跨设备协作时，先阅读 [Notion 配置与实测清单](notion-api.md)。正式版逐页授权，默认本地。只有选定正文可以同步。已有任务引用和设备文件不会随正文发送。

<img src="screenshots/after-window-light.png" width="650" alt="普通窗口中的日期、任务和中英文笔记">
<img src="screenshots/after-today-dark.png" width="300" alt="同一日计划的深色边缘面板">

## 已完成的工作与边界

| 验证层次 | 结果 |
| --- | --- |
| 本机实现及验证 | 两个应用包通过构建和临时签名校验。26 套件、251 项测试通过。双窗口复用、日期和任务身份、原生 Markdown、离线读写、新进程恢复、导出与设备资源映射有本机证据 |
| 部分验证 | 实际 AppKit 控件和模拟输入事件覆盖焦点、中文标记文本、快捷键和快速切换。真实输入法候选窗、跨屏、系统辅助功能及外部程序实际启动待验 |
| 需要真实凭证 | REST 客户端、逐页授权、双向同步、只读缓存、限流和冲突保留已用夹具验证。Keychain 实际存取、Notion 解析和桌面回退、Windows 协作、Codex MCP OAuth 往返没有实测。两个外部提供商探测按配置跳过 |
| 明确取舍 | 仅映射已存在的页面。复杂块交由 Notion，拒绝危险的整页覆盖。在线 AI Capture 不获取已有项目及任务列表，因此按名称更新受限。未部署自建 MCP、OAuth 服务、公开 webhook 或跨设备本地路径同步 |
| 后续实测 | macOS 14/15、物理断网、异常断电、大规模授权库和长期能耗尚无结论。隐藏时 RSS 在短时样本中增加约 9.5 MiB，详见性能记录 |

## 文档与源码

| 主题 | 阅读入口 |
| --- | --- |
| 原有系统、方案评估和设计决策 | [架构与 ADR 1–6](architecture.md) |
| Window、Edge、浮动、输入焦点、隐藏及几何恢复 | [窗口设计](windows.md) · [PanelController](../../Sources/SidePad/PanelController.swift) |
| 编辑器选型、交互、格式和性能 | [编辑器说明](editor.md) · [编辑器源码](../../Sources/SidePad/Editor) |
| Today、Inbox、Thread 引用、备份和迁移 | [数据模型和恢复](daily-storage.md) · [任务存储](../../Sources/SidePad/WorkspaceStore.swift) |
| 隐私与同步状态机 | [授权与冲突](daily-storage.md) · [同步引擎](../../Sources/SidePad/Workspace/DocumentSync.swift) · [威胁模型](security.md) |
| Notion REST、支持矩阵和配置 | [API 及测试工作区](notion-api.md) · [客户端](../../Sources/SidePad/Threads/Sync/NotionDocumentClient.swift) |
| 交接、Codex、MCP 和项目恢复 | [macOS 与 Windows 操作指南](agent-workflow.md) · [本地动作](../../Sources/SidePad/AgentWorkflow) |
| 构建、测量、视觉证据、遗留风险与复验 | [验收报告](verification.md) |

## Git 提交导览

| 提交 | 内容 |
| --- | --- |
| `315ad67` | 上阶段界面、交互和动效集成基线，73 个文件 |
| `a658cf0`、`86095ad`、`773a267` | 架构记录、日期与任务模型、双窗口基础 |
| `d5c3587`、`3720dce` | 受限的 Notion REST、文档持久化与队列 |
| `daafb0e`、`0966719` | 原生 Markdown、存储设置、只读预览和冲突界面 |
| `c283cf8`、`34d7214` | 发送前授权、等待远端变更、交接和工作区资源 |
| `340b3b1`、`21276b6`、`23e9ca4` | 路径、隐私、撤销、日计划和两个容器的界面集成。三项关联变更应一起评审 |
| `913d7d5`、`3e16843`、`07583d2` | 历史链接、交接排除、威胁模型、原生探测和验收材料 |
| 本次文档提交 | 交付索引与根目录使用说明 |

## 审阅和后续合并

在当前功能分支上检查完整差异。基线 SHA 固定，后续 main 可能继续前进。

~~~sh
git status --short --branch
git merge-base main HEAD
git log --oneline --reverse 315ad67..HEAD
git diff --stat 315ad67...HEAD
git diff --check 315ad67...HEAD
sh scripts/build-threads-app.sh
sh scripts/build-threads-app.sh --demo-v2
sh scripts/test.sh
~~~

按 [手工复验清单](verification.md) 优先确认升级恢复、中文输入、权限与真实测试页面。再次核对临时目录、密钥、用户文档和真实截图均未进入差异。新版本若遇到无法解释的冲突，应先保留两份内容，暂停发布。

只有另获发布授权后，才执行 `git fetch origin main` 并比较 `git diff origin/main...HEAD`。如果远端已有新提交，在功能分支按项目流程整合并复测。获得推送许可后可用 `git push -u origin feature/local-first-notion-workspace` 发布分支，向 main 发起草稿 PR，附验证结果和待验清单。待保护规则、CI、评审及合并授权满足后再通过仓库允许的方式合并，最后核对远端 SHA。禁止强推和覆盖其他人的更改。当前交付没有执行这些后续步骤。
