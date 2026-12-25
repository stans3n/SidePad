# SidePad

**0.9.1** · macOS 26+ · English & 简体中文 · [MIT](LICENSE)

[English](#english) · [简体中文](#简体中文) · [Keyboard shortcuts / 快捷键](#shortcuts)

## English

SidePad keeps your daily tasks and Markdown notes together on your Mac. Plan in a full window, then press **⌥⌘E** to tuck the same workspace against the edge of your screen. Your draft, text selection and undo history stay with you.

Tasks, notes and project checkpoints work offline without an account.

### Install from source

You'll need macOS 26 or later, Xcode 26 or later with the macOS 26 SDK or newer, Git and Python 3. Open Xcode once to finish setup, then run these commands in Terminal.

```sh
git clone https://github.com/stans3n/SidePad.git
cd SidePad
sh scripts/build-threads-app.sh
open -R .build/SidePad.app
```

Finder will select **SidePad.app**. Drag it to **Applications**, then open it from there. Click the SidePad icon in the menu bar to show or hide the workspace. To change the interface language, press **⌘,** and use the language menu at the top of Settings.

**Updating SidePad** — Quit SidePad, run `git pull --ff-only` in the original SidePad folder, then repeat the last two commands above. Replace the copy in Applications with the newly built app.

### Plan your first day

1. Open **Today** and press **⌘N**. Enter a task such as “Send the meeting agenda” and choose **Add Task**. To plan ahead, browse to another day first. The task defaults to the date on screen.
2. Draft the agenda in the notebook beside your tasks. Use the toolbar to add headings, links and checklists. In a narrow panel, open **Aa** to see the formatting tools and Markdown source.
3. Press **⌥⌘E** to keep the agenda beside your meeting window. Right-click the menu bar icon to choose **Dock to Left** or **Dock to Right**. Choose **Pin** to keep the panel visible or **Auto Hide** to let it slide away.
4. For a follow-up without a date, press **⌘N** and choose **Inbox** under **Place in**. In **Tasks**, drag it from **Inbox** to **Today** when you're ready to work on it.

In Tasks, use **Inbox** in the header to jump to unscheduled items. Use **⌘Z** to undo a completion or move.

### Adjust the edge panel

The navigation rail faces the center of the screen. It sits on the left when the panel is docked right and on the right when docked left.

**Tasks**, **Projects** and **Websites** share a default size of 480 × 800 pt on larger displays. On smaller displays, all three adjust to the available space. **Today** keeps its own compact size.

Drag the panel edge to resize the current section. SidePad restores that size the next time you open the section, even after a restart or update. All websites share one size. To reset a section, open **Settings → General → Edge panel sizes** and click **Restore Defaults** next to its name.

### Pick up a project later

In **Projects**, choose **New Project…** and write down the **Next Step**. Before you stop, save a **Checkpoint** with what changed and where to resume. When you return, **Resume Workspace** can reopen linked resources. **Agent Handoff** lets you preview a Markdown summary to share.

### Websites and optional services

- **Websites** — Press **⌥⌘N**, enter a domain or URL and add the site. Click the active site again for navigation, refresh and sleep controls. Save unfinished forms before putting a site to sleep or opening a third site. SidePad keeps up to two pages active in memory.
- **Notion** — Connect in **Settings → Notion**, then choose which daily or project notebooks to sync. Sync covers notebook text, including Markdown checklists. Scheduled tasks, project history and attachments stay separate.
- **AI Capture** — Choose a provider in **Settings → AI Capture**. Type a note in the capture field and press **⌘Return** to review suggested changes before applying them. The provider receives your submitted text, date context and any selected attachment details or extracted text.

## 简体中文

SidePad 把每日任务和 Markdown 笔记放在同一个 Mac 工作区里。你可以在普通窗口中安排一天的工作，再按 **⌥⌘E** 把工作区贴到屏幕边缘。切换时，草稿、选中的文字和撤销记录都会保留。

任务、笔记和项目检查点都能离线使用，无需注册账号。

### 安装

需要 macOS 26 或更高版本、Xcode 26 或更高版本（含 macOS 26 或更新的 SDK）、Git 和 Python 3。首次使用 Xcode 时，先打开它完成初始化，再在“终端”中运行以下命令。

```sh
git clone https://github.com/stans3n/SidePad.git
cd SidePad
sh scripts/build-threads-app.sh
open -R .build/SidePad.app
```

访达会选中 **SidePad.app**。把它拖到“应用程序”文件夹，再从那里打开。点按菜单栏中的 SidePad 图标可以显示或隐藏工作区。按 **⌘,** 打开设置，在顶部的语言菜单中选择“简体中文”。

**更新 SidePad** — 先退出应用，在原来的 SidePad 源码目录里运行 `git pull --ff-only`，再执行上面的最后两条命令。用新生成的应用替换“应用程序”中的旧版本。

### 安排第一天的工作

1. 打开**今天**，按 **⌘N**，输入“发送会议议程”，再点**添加任务**。想安排明天的工作，可以先切换到明天，新任务会默认使用当前显示的日期。
2. 在任务旁边的笔记本里起草议程。用工具栏插入标题、链接和清单。面板较窄时，点 **Aa** 就能查看格式工具或切换到 Markdown 源码。
3. 按 **⌥⌘E**，把议程放在会议窗口旁。右键点按菜单栏图标，选择**停靠在左侧**或**停靠在右侧**。选择**固定**可让面板保持可见，也可以开启**自动隐藏**。
4. 会后有暂时定不下日期的事项，按 **⌘N**，在“添加到”中选择**收件箱**。准备开始时，打开**任务**，把它从**收件箱**拖到**今天**。

在任务页点击顶部的**收件箱**可直达未排期事项，按 **⌘Z** 可撤销完成或移动操作。

### 调整贴边面板

导航栏始终朝向屏幕内侧。从屏幕右侧呼出时，导航栏在面板左边。从左侧呼出时，导航栏在面板右边。

**任务**、**项目**和**网站**默认使用相同的宽高。大屏上默认为 480 × 800 pt，屏幕较矮时，三个栏目会缩到相同高度。**今天**保留独立的紧凑尺寸。

拖动面板边缘可以调整当前栏目的大小。下次呼出时，SidePad 会恢复该栏目的尺寸，重启或更新后也会保留。所有网站共用一个尺寸。要让某个栏目恢复到统一大小，打开**设置 → 通用 → 贴边面板尺寸**，点按该栏目旁的**恢复默认**。

### 继续上次的项目

在**项目**中选择**新建项目…**，写下**下一步**。暂停工作前，保存一个**检查点**，记下已经完成的内容和下次从哪里开始。回来后，选择**恢复工作区**重新打开关联的资源。需要把进度交给智能体时，选择**交接给智能体**，先预览 Markdown 摘要，再决定分享哪些内容。

### 网站与可选服务

- **网站** — 按 **⌥⌘N**，输入域名或网址并添加。再次点按当前网站，可以前进、后退、刷新或让网页休眠。SidePad 最多同时保留两个活动网页。让网页休眠或打开第三个网站前，请先保存未提交的表单内容。
- **Notion** — 在**设置 → Notion** 中建立连接，再选择要同步的每日笔记本或项目笔记本。同步范围包括笔记正文和 Markdown 清单。已排期的任务、项目历史和附件单独保存。
- **AI 速记** — 在**设置 → AI 速记**中选择服务。在速记输入框中写下想法，按 **⌘Return** 预览建议，确认后再应用。服务提供方会收到你提交的文字、日期信息，以及所选附件的相关信息或提取出的文本。

<a id="shortcuts"></a>

## Keyboard shortcuts / 快捷键

| Shortcut | In SidePad | 功能 |
| --- | --- | --- |
| ⌥⌘E | Switch between window and edge panel | 切换窗口与边缘面板 |
| ⌃⌘S | Show or hide the window sidebar | 显示或隐藏窗口侧边栏 |
| ⌘N | Add a task | 添加任务 |
| ⌥⌘← / ⌥⌘→ | Previous or next day in Today | 在“今天”中切换到前一天或后一天 |
| ⇧⌘X | Toggle a Markdown checklist item | 切换 Markdown 清单项的完成状态 |
| ⌥⌘N | Add a website | 添加网站 |
| ⌃⌘W | Open controls for the current website | 打开当前网站的控制菜单 |
| ⌘, | Open Settings | 打开设置 |
