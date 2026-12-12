# SidePad 界面审计与改进

2026-12-12 · 基线 `dd069709` · 本地 macOS 应用

这次集中处理了四个高频动作。打开面板时能看出当前工作区，返回项目时能找回搜索位置，编辑时只有一处保存入口，审阅提案时能看清将要写入的内容。Tasks、Threads、网站、设置和窗口控制继续使用原有 SwiftUI 与 AppKit 架构。

[初始审计和优先级](audit.md) · [视觉规范](design-system.md) · [交互与动效](interaction-motion.md) · [构建、测试和限制](verification.md) · [独立后续规划](roadmap.md)

## 底部横条和灰色直角

两张图都包含实际桌面阴影。第一张是收到反馈后在中间版本复现的状态。它与下文的原始基线分开记录。

| 修正前 | 修正后 |
| --- | --- |
| ![底部灰色短横条和圆角外面的方框](before/edge-first-pass.png) | ![透明缩放区与圆角阴影](after/edge.png) |

底部拖动区保留了交互，去掉了可见的短横条和空闲工具栏上方的分隔线。玻璃根视图和内部内容使用相同的圆角裁剪，保留原生阴影。另见 [浅色浮窗](after/floating.png)、[深色浮窗](after/floating-dark.png) 和 [反向显隐后的边缘](after/edge-reverse.png)。

## 原生窗口对比

使用相同的 V2 示例项目。以下链接指向全尺寸 PNG。界面语言为英语，日期沿用系统区域设置。

| 场景 | 基线 | 更新后 | 重点 |
| --- | --- | --- | --- |
| Threads 首页 | [原图](before/projects.png) | [原图](after/projects.png) | 常用项目和下一步。未配置 AI 时收起输入框 |
| 项目详情 | [原图](before/resume.png) | [原图](after/resume.png) | 上次记录、下一步、检查点和分组 |
| All Projects | [原图](before/browser.png) | [原图](after/browser.png) | 子项目缩进、固定与搜索 |
| 最小窗口 | [原图](before/minimum.png) | [原图](after/minimum.png) | 280 × 280 pt 的内容可见范围 |
| 窄窗深色 | [原图](before/narrow-dark.png) | [原图](after/narrow-dark.png) | 300 × 510 pt 的长行换行 |
| 宽窗深色 | [原图](before/wide-dark.png) | [原图](after/wide-dark.png) | 540 × 640 pt 的层级与留白 |
| Today | [原图](before/today.png) | [原图](after/today.png) | 日期、剩余数和内容适高 |
| Tasks | [原图](before/tasks.png) | [原图](after/tasks.png) | 页标题、对齐、完成状态 |
| Tasks 深色 | [原图](before/tasks-dark.png) | [原图](after/tasks-dark.png) | 选中态、复选按钮和辅助文字 |
| 设置 | [原图](before/settings.png) | [原图](after/settings.png) | 原生分组与可调整窗口 |
| 常规审阅 | [原图](before/review.png) | [原图](after/review.png) | 三项变更共享一个滚动区 |
| 最小窗口审阅 | [原图](before/review-small.png) | [原图](after/review-small.png) | 变更列表可读，确认与取消固定 |

| 280 × 280 pt 审阅基线 | 280 × 280 pt 审阅更新后 |
| --- | --- |
| <img src="before/review-small.png" width="280" alt="列表被压缩到看不见"> | <img src="after/review-small.png" width="280" alt="可以滚动核对每一项操作"> |

### 补充状态

- [Checkpoint](after/checkpoint.png) 与 [最小窗口](after/checkpoint-small.png) 展示中文草稿和独立保存区。
- [AI Capture](after/capture.png) 与 [最小窗口](after/capture-small.png) 展示附件、模型可用性和发送提示。
- [AI 设置](after/settings-ai.png) 与 [附件设置](after/settings-attachments.png) 均来自离线示例。
- 本地 WebKit 状态样例包括 [加载](after/web-loading.png)、[断网与重试](after/web-retry.png) 和 [休眠](after/web-sleep.png)。

## 代码范围与取舍

下表相对于 [Sources/SidePad](../../Sources/SidePad)。没有改动项目 Markdown 格式、工作区存储键、模型请求协议、依赖、Sync 实现或构建脚本。

| 文件 | 决策 |
| --- | --- |
| DesignSystem.swift | 统一样式、动效、按钮、编辑器、焦点和错误提示。保留系统控件 |
| PanelMaterial.swift、PanelController.swift、EdgeTriggerMonitor.swift | 统一窗口裁剪，单个显示链接驱动可中断显隐，防止自动隐藏打断操作，缩放结束保存 |
| SidePadApp.swift、SettingsView.swift | 复用可缩放设置窗口，支持直达 AI 页。退出时保护未保存的检查点与上下文 |
| WorkspaceView.swift、WorkspaceStore.swift | 工作区标题、竖栏状态、任务行、右键菜单、录入草稿和批量清除确认。减少重复排序及中间写入 |
| WebContent.swift | 沿用单一 WKWebView，按当前导航显示加载、失败和重试 |
| Threads/ThreadsView.swift、Threads/ThreadsCoordinator.swift | 合并导航与保存状态，保留查询和草稿。审阅与检查点分别占用完整内容区 |
| Threads/ProjectMemoryViews.swift、Threads/ProgressMemoryViews.swift、Threads/ThreadOverviewViews.swift | 下一步、历史、进度与检查点统一使用同一文字和展开规则。减少无关动画 |
| Threads/CaptureComposerView.swift、Threads/IntentPlanPreviewView.swift、Threads/Attachments/AttachmentSettingsView.swift | 缩小文本变化触发的刷新范围。保留原生多行输入、完整变更预览和附件提示 |
| AI/AISettingsView.swift、AI/AISettingsStore.swift | 服务选择、连接状态、清除凭据确认与输入范围说明 |
| AI/AIProvider.swift、AI/CodexCLIProvider.swift、AI/CredentialStore.swift、AI/DeepSeekProvider.swift、AI/IntentPlan.swift | 统一用户可见的服务、校验与失败提示。既有解析能力与传输方式保留 |
| [PanelMaterialTests](../../Tests/SidePadTests/PanelMaterialTests.swift)、[WorkspaceInteractionTests](../../Tests/SidePadTests/WorkspaceInteractionTests.swift) | 回归覆盖窗口、状态、持久化、键盘相关逻辑和网站错误。根目录 README 更新使用说明与截图 |

## 独立评审与复核

三条独立源码评审分别关注视觉层级、macOS 交互与数据风险、SwiftUI / AppKit 动效与性能，交叉检查可访问性与回归。主要决定及依据如下。

- 项目树叶节点曾占用父节点的展开箭头位置。用相同列宽对齐后再按深度缩进。保留熟悉的竖栏、图钉和双层项目入口。
- 多个保存按钮和快捷键竞争时，优先保留编辑上下文。将保存集中到当前草稿，独立对待提案与检查点。保留任务标题打开历史，改名在任务菜单中提供。
- 反向显隐问题通过逐次记录位置和系统事件复核。真实缩放与系统调整分别处理。原生 sheet 经测试可以恢复选区，避免额外的强制聚焦逻辑。
- 定位窗角时保留原生阴影，使用实际桌面取景检查。所有正式截图、计时方法、跳过项和仍需真机验证的范围见 [验证记录](verification.md)。
