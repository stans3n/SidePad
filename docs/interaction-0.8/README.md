# SidePad 0.8.0（10）本机验收

2026 年 12 月 13 日 · macOS 26.7.3（25G342）· Xcode 26.3（17C529）· Apple 芯片 · Release

**[并排查看 13 组前后截图](compare.html)**　[原生交互记录](checks/after.txt)　[基线记录](checks/before.txt)　[重启](checks/reopen.txt)　[回归测试](checks/tests.txt)　[应用包校验](checks/package.txt)

本次已启动仓库下的 `.build/SidePad.app`，系统报告一个 `local.SidePad` 实例，版本 0.8.0，进入“今天”页。运行中的主包保持原来的存储目录、偏好键、钥匙串标识和 WebKit 数据位置。没有清空工作区、重建用户资料或向真实库写入测试任务。

## 快速使用

| 操作 | 入口 |
| --- | --- |
| 完全隐藏或常驻侧栏 | 点红黄绿右侧的开关，或按 **⌃⌘S**。窄窗也可常驻。 |
| 临时查看侧栏 | 在当前窗口左边内侧约 6 pt 处停留。选中页面后收回。浮出时点开关可改为常驻。 |
| 新增任务或网站 | 点底部 **＋**。菜单向正文展开。按 Esc 先关菜单。 |
| 切换普通窗和面板 | 点 **＋** 上方的停靠或展开按钮，或按 **⌥⌘E**。面板顶部图钉控制自动隐藏，置顶由设置单独控制。 |
| 打开网站控制 | 再点当前网站、右键点活动网站，或按本版新增的 **⌃⌘W**。右键点休眠网站可直接编辑设置。 |
| 移动或缩放 | 用侧栏顶端空白或隐藏后的系统标题区移动窗口、双击缩放。用面板顶部短横柄拖离。 |
| 设置 | **⌘,** 打开。分类支持点按、左右键与空格。普通窗用 **⌘[** 返回，面板使用独立设置窗。 |

## 前后对照

左图来自修改前的提交 `c56097a`，右图来自应用源码 `9cd4b70`。两组均在同一台 Mac 上，以 Release 配置编译原生 V2 演示包，使用隔离样例和离线网页。用系统按窗口截取 PNG，保留原始 2× 像素。旧图来自基线源码重建，无法据此证明它与旧安装包逐字节相同。贴边网页的新版截图保留了首行点击与表单输入的结果。

| 0.7.2（9） | 0.8.0（10） |
| --- | --- |
| ![侧栏收起后仍占 82 pt](screenshots/before-collapsed.png) | ![侧栏完全隐藏，开关仍在红黄绿右侧](screenshots/after-collapsed.png) |
| ![原内嵌设置](screenshots/before-settings-inline-zh-dark.png) | ![静态分类和统一的取值菜单](screenshots/after-settings-inline-zh-dark.png) |
| ![原网站标题与内容](screenshots/before-website.png) | ![网页从正文顶部开始](screenshots/after-website.png) |
| ![原右侧面板](screenshots/before-edge-right.png) | ![图钉置于箭头下，底部三个操作固定](screenshots/after-edge-right.png) |

## 实测记录

1. **侧栏与焦点**　用原生窗口事件依次完成[完全隐藏](screenshots/after-collapsed.png) → [左缘浮出](screenshots/after-peek.png) → [点击项目并自动收回](screenshots/after-project-hidden.png) → 再次浮出 → 点击开关 → 指针移开后保持常驻。触发带从左缘内侧 4 pt 开始，宽 6 pt，进入与离开的延时分别为 160 和 280 ms。快速掠过、Esc、重入限制、点击外部与菜单优先级均有检查。540、701、702、703、900、1280 pt 六个宽度都能在 192 和 0 pt 间切换，开关中心不动。普通窗覆盖 540 × 440、900 × 720、1280 × 850 和原生全屏。
2. **编辑现场**　在 800 pt 宽度跨越单双列布局，编辑器焦点、选区与撤销管理器保持。悬停浮出时还校验了编辑器边界和滚动位置。打开设置、切换语言、返回原笔记后复查了选区、焦点与撤销管理器。编辑器回归使用标记文本模拟组字。工作区切换容器及退出全屏后仍使用同一个视图宿主。
3. **贴边和浮动**　在 420 × 280 面板检查左侧的 [36](screenshots/after-rail-left-minimal.png) / [40](screenshots/after-rail-left-compact.png) / [44](screenshots/after-rail-left-standard.png) pt 及右侧的 [36](screenshots/after-rail-right-minimal.png) / [40](screenshots/after-rail-right-compact.png) / [44](screenshots/after-rail-right-standard.png) pt 图标栏。[滚动 16 个网站](screenshots/after-rail-many.png)前后，加号底部都距窗口底边 41 pt。普通窗、浮出侧栏、左右贴边及浮动的添加菜单均在正文一侧弹出，Esc 后原焦点恢复。负坐标屏幕的翻边逻辑另有几何测试。
4. **设置**　普通窗与 480 × 400、620 × 560 独立设置窗覆盖中英文与深浅色。分类悬停和跨项拖动未换页，方向键、快速连续点按、跨窗口保持分类均通过。另见[键盘焦点](screenshots/after-categories-keyboard.png)、[窄窗语言](screenshots/after-settings-system-small.png)、[延时](screenshots/after-settings-zh-delay.png)、[AI 速记](screenshots/after-settings-ai-zh.png)、[附件](screenshots/after-attachments-small.png)和[高对比度面板](screenshots/after-edge-reduced-zh.png)。降低透明度与减弱动态效果通过测试包注入应用读取的值，未改动系统设置。
5. **网页**　900 × 720 常驻窗口中的网页视图为 708 × 720 pt。点击首行链接后文字变化。[隐藏](screenshots/after-website-hidden.png)时仅保留系统控件所需的标题区，[浮出](screenshots/after-website-peek.png)时网页尺寸与滚动位置保持。网页控制打开时浮层不收回。用拖柄事件[转为浮动面板](screenshots/after-website-floating.png)，再调用停靠操作。普通窗、面板、切换语言和设置往返后，检查了同一个 WKWebView、脚本标记和输入框中的中英文内容。注入离线失败后可重试，另测了[休眠](screenshots/after-sleeping.png)和唤醒。
6. **系统辅助功能树**　另在无探针的隔离应用中实际点击“今天 → 任务 → 设置 → 返回 → 网站”，每层仅当前项选中。两项添加操作均打开对应表单，再取消。语言菜单只有三项，勾选当前值，切换为英文后界面更新。网站控制、Esc、右键编辑休眠站点、唤醒和隐藏时的快捷键可用。发现菜单箭头导致辅助功能按钮重复后，已修正并在最终 Release 复查语言、两项启动菜单和返回按钮各只有一个操作入口。返回项目页后可打开具体项目。
7. **[重新启动](screenshots/after-reopened.png)**　退出隔离应用再启动，普通窗、中文、隐藏偏好、示例项目、任务及当天笔记内容保留。临时浮层未写入偏好。授权与同步任务均为零，未预载网站。旧版收起偏好沿用原键 `SidePad.presentation.desktopSidebar`，原值 false 对应完全隐藏。

## 回归和构建

Swift Testing 共 29 个套件、265 项，**263 项通过，0 项失败，2 项跳过**。跳过的 `syntheticScenariosUsingExistingConfiguration` 和 `liveCodexSyntheticParse` 依赖真实服务。Swift Testing 总计行包含跳过项。检查覆盖本地存储与失败回滚、只读、每日笔记、任务、项目、附件、网站、模拟 Notion 同步、AI 审核及窗口交互。

在有图形会话的 Mac 上，从仓库根目录可复跑下列命令。原生探针会临时打开测试窗、进入全屏并将截图与记录写到命令输出的临时目录。最后一条仅验证临时组装的主包。

```sh
sh scripts/test.sh
SIDEPAD_PROBE_CONFIGURATION=release sh scripts/phase-ii-probe.sh both
sh scripts/build-threads-app.sh --verify-only
```

正式构建使用 `sh scripts/build-threads-app.sh`。脚本先验证临时包，再检查同标识进程是否已经退出。旧主包压缩并校验后才切换。启动用 `open .build/SidePad.app`。本次另存了 `.build/SidePad-0.8.0-10-arm64.zip`。旧包归档为 `.build/SidePad-Archives/20261213-040907-498031/0-SidePad Threads.zip`，归档内可执行文件的 SHA-256 与切换前相同。归档仅含程序，用户资料仍在原位置。

## 仍需验证

- **硬件与辅助功能**　实测系统为 macOS 26.7.3。最低版本 26.0、实体多显示器切换、真实中文输入法候选与 VoiceOver 朗读尚未验证。未逐项人工核查 Finder、Dock 和“关于”面板的本地缓存。
- **联网与用户资料**　真实 Notion 账号往返、在线 AI、已登录网页的会话续用与全部历史资料逐条比对未执行。正式库只做启动确认，截图和写入测试均在隔离库完成。
- **性能**　未采集同条件的首帧、主线程或卡顿分布。测试时长只反映本轮测试执行时间。
- **公开分发**　当前为本机 arm64 构建，签名完整性和资源自检通过。签名类型为 ad hoc，未做 Developer ID 签名、公证、票据装订、干净机器安装或商店分发验证。本次未推送或发布。
