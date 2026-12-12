# 设置分类切换 · 实机逐帧记录

[返回验收报告](README.md) · [窗口事件与时间](checks/after.txt) · [分类控件源码](../../Sources/SidePad/SettingsCategoryPicker.swift)

在 900 × 720 pt 的同一窗口上，先点击第三个分类，再从该位置拖回「通用」。下表用的是合成项目和 WindowServer 实际捕获的画面。点击图片可放大查看。

| 动作 | 英文 · 浅色 | 简体中文 · 深色高对比度外观 |
| --- | --- | --- |
| 1　通用 | [![英文 1　通用](screenshots/after-glass-start.png)](screenshots/after-glass-start.png) | [![中文 1　通用](screenshots/after-glass-zh-start.png)](screenshots/after-glass-zh-start.png) |
| 2　点击 AI 速记，玻璃滑块移动中 | [![英文 2　点击 AI 速记，玻璃滑块移动中](screenshots/after-glass-15.png)](screenshots/after-glass-15.png) | [![中文 2　点击 AI 速记，玻璃滑块移动中](screenshots/after-glass-zh-15.png)](screenshots/after-glass-zh-15.png) |
| 3　到达 AI 速记 | [![英文 3　到达 AI 速记](screenshots/after-glass-260.png)](screenshots/after-glass-260.png) | [![中文 3　到达 AI 速记](screenshots/after-glass-zh-260.png)](screenshots/after-glass-zh-260.png) |
| 4　按住并向左拖，松手前保留当前页 | [![英文 4　按住并向左拖，松手前保留当前页](screenshots/after-glass-drag.png)](screenshots/after-glass-drag.png) | [![中文 4　按住并向左拖，松手前保留当前页](screenshots/after-glass-zh-drag.png)](screenshots/after-glass-zh-drag.png) |
| 5　连续点选后停在 Notion | [![英文 5　连续点选后停在 Notion](screenshots/after-glass-rapid.png)](screenshots/after-glass-rapid.png) | [![中文 5　连续点选后停在 Notion](screenshots/after-glass-zh-rapid.png)](screenshots/after-glass-zh-rapid.png) |

## 全部采样与辅助功能

用户点击后异步请求截取四帧。下列时间为实测发起截图的毫秒数，系统捕获有延迟，不能据此计算屏幕帧率或精确过渡时长。文件名中的数值为计划时间。点击序列、拖动和快速切换分别测试。

| 条件 | 聚焦与右方向键 | 起点 | 第 1 帧 | 第 2 帧 | 第 3 帧 | 第 4 帧 | 拖动 | 快速切换 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 英文浅色 | [键盘焦点](screenshots/after-glass-keyboard.png) | [通用](screenshots/after-glass-start.png) | [43 ms](screenshots/after-glass-15.png) | [66 ms](screenshots/after-glass-65.png) | [123 ms](screenshots/after-glass-120.png) | [266 ms](screenshots/after-glass-260.png) | [中间位置](screenshots/after-glass-drag.png) | [Notion](screenshots/after-glass-rapid.png) |
| 中文深色 | [键盘焦点](screenshots/after-glass-zh-keyboard.png) | [通用](screenshots/after-glass-zh-start.png) | [48 ms](screenshots/after-glass-zh-15.png) | [67 ms](screenshots/after-glass-zh-65.png) | [124 ms](screenshots/after-glass-zh-120.png) | [270 ms](screenshots/after-glass-zh-260.png) | [中间位置](screenshots/after-glass-zh-drag.png) | [Notion](screenshots/after-glass-zh-rapid.png) |
| 中文，减弱动态效果并降低透明度 | [键盘焦点](screenshots/after-glass-reduced-zh-keyboard.png) | [通用](screenshots/after-glass-reduced-zh-start.png) | [40 ms](screenshots/after-glass-reduced-zh-15.png) | [67 ms](screenshots/after-glass-reduced-zh-65.png) | [121 ms](screenshots/after-glass-reduced-zh-120.png) | [269 ms](screenshots/after-glass-reduced-zh-260.png) | [中间位置](screenshots/after-glass-reduced-zh-drag.png) | [Notion](screenshots/after-glass-reduced-zh-rapid.png) |

- 右方向键从「通用」切到 Notion，原生焦点环保留。拖动只预览位置，释放后才切换。额外的窗口回归测试覆盖在轨道外释放后取消。
- 六次点击按 Notion、附件、通用、AI 速记、附件、Notion 的顺序发出，每次请求间隔 26 毫秒。三组都以 Notion 为最终选项，宿主对象相同。
- 减弱动态效果与降低透明度仅在临时演示副本中注入。该组第一张点击后截图已经显示最终选项。直接拖动时仍能跟随指针。真实系统偏好没有改动。
- 开发中检查过[原生分段控件](screenshots/intermediate-native.png)与[蓝色滑块试验](screenshots/intermediate-prototype.png)。两张中间图均非最终界面，正式包使用上述玻璃滑块。
