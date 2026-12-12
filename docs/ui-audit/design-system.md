# SidePad 视觉规范

目标是让用户打开边缘面板就能找到当前任务、上次进度和下一步。原生窗口负责层次和材质，工作区负责内容。界面用英语，日期跟随系统区域。保留用户输入、中文项目名及 Markdown 原文。

## 层级

| 层次 | 规则 | 应用 |
| --- | --- | --- |
| 全局 | 固定竖栏。当前工作区同时具有强调色背景、短竖标和选中语义。图钉用符号状态表达 | Today、Tasks、Threads、网站。网站列表可以独立滚动 |
| 页面 | 同一行内左侧放标题或带目的地的返回按钮，右侧放当前页操作，留空部分可拖动 | 普通顶栏高 44 pt。Today 用 58 pt 显示本地日期和剩余数。网站长标题中间省略 |
| 主内容 | 标题下先显示需要继续的工作。任务标题和下一步优先于日期、状态、数量 | 项目详情按 Previous、Next Step、History / Checkpoint、折叠分组排列。项目树给叶节点预留展开列，按深度缩进 |
| 操作 | 一次只强调当前的提交动作。无草稿时显示 New Task。编辑时变为 Unsaved / Reload / Save | Checkpoint 和 Review changes 各自使用一个可滚动正文和固定操作区。平时底部留白，隐藏缩放手柄 |
| 低频操作 | 同一动作在菜单和右键里保持相同措辞与顺序。破坏性动作隔开 | 任务更多操作、项目状态、网站控制。批量清除、放弃已编辑的检查点、删除凭据均有确认 |

## 共用值与组件

共用定义位于 [DesignSystem.swift](../../Sources/SidePad/DesignSystem.swift)。使用 SwiftUI 和系统语义色。局部结构尺寸由 [WorkspaceView.swift](../../Sources/SidePad/WorkspaceView.swift) 的 RailMetrics、HeaderMetrics 和 TaskLayout 负责。

| 项目 | 标准 |
| --- | --- |
| 字号 | 页面用 title2 semibold，组标题用 headline，主要文字用 body，说明用 callout，日期和轻量元数据用 caption。图标基准为 15 pt medium，竖栏图标为 20 pt |
| 空间 | 标签间 4 pt，行内边距 8 pt，页面水平边距与主要分组间距 16 pt，对话框内边距 20 pt。密集任务区单独控制列对齐 |
| 点击区域 | 一般行高至少 36 pt，常规图标目标 32 pt。竖栏宽 36 / 40 / 44 pt，点击区宽 32 / 38 / 38 pt。紧凑附件移除与展开箭头有单独尺寸 |
| 颜色 | 正文 primary，说明 secondary，操作与焦点用系统 accentColor。背景 windowBackgroundColor，输入 textBackgroundColor，分隔 separatorColor，错误 systemRed 配合图标和文字 |
| 按钮 | PadRowStyle 只改变背景。选中用 16% 强调色，悬停用 5.5% 前景色，按下用 11%。禁用时透明度 48%，停止悬停和按压反馈。带文字的主要提交沿用系统按钮 |
| 输入 | PadTextField 与 padField 共用 8 pt 连续圆角。默认描边 0.5 pt，提高对比度时 1 pt，聚焦时强调色 2 pt。减少透明度时输入和面板底色不透明 |
| 输出 | PadNotice 提供可选择的错误详情，必要时保留重试或另存。空列表说明下一步，网站加载、休眠及失败各有独立状态 |
| 层次与阴影 | 面板外圆角 20 pt，只保留 NSPanel 原生阴影。列表和编辑器无需独立投影。分隔线只用于划分不同内容或确认区 |

## 窗口边缘

在 [PanelMaterial.swift](../../Sources/SidePad/PanelMaterial.swift) 中，macOS 26 的玻璃根视图和内容层共享圆角与裁剪。只设置玻璃的 cornerRadius 和内部内容裁剪时，浅色桌面上仍能看见直角外框。旧系统保留 NSVisualEffectView 的可拉伸蒙版，避免每次改变尺寸都创建整幅位图。原生窗口阴影保持开启。

贴边的 Tasks、Threads 和网站在底部保留 8 pt 透明拖动区，移入时显示缩放光标。Today 按内容定高并独立调宽。浮窗保留角落的缩放区域。底部工具栏和侧栏加号都无需可见横杠。

## 复查界面时

- 用浅色桌面和深灰桌面各看一次浮窗四角，再核对贴边和快速反向显隐。取包含桌面的矩形截图，单窗口无阴影截图看不到外框问题。
- 用 280 × 280 pt 检查确认、取消和保存按钮，用窄屏检查中英文长标题。内容应可滚动，主要动作可达。
- 检查无数据、未配置、只读和冲突分支。状态不能只靠颜色表达。保留 AppKit 的文本选择、编辑菜单和系统键盘焦点。

参见 [交互与动效](interaction-motion.md) 和 [实际验证范围](verification.md)。
