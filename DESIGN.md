---
name: 手机工位
description: Android 应用与 Mac 主窗口、设置窗口、菜单栏控制中心的原生界面事实记录
colors:
  android-held-light: "#2E8552"
  android-held-dark: "#76B189"
  android-on-held-light: "#FFFFFF"
  android-on-held-dark: "#101114"
  android-waiting-light: "#995A18"
  android-waiting-dark: "#EDA85C"
  android-error-light: "#BA3833"
  android-error-dark: "#ED736B"
  android-page-light: "#F2F3F5"
  android-page-dark: "#101114"
  android-card-light: "#FFFFFF"
  android-card-dark: "#1C1E24"
  android-well-light: "#EEEFF3"
  android-well-dark: "#2A2D34"
  android-muted-light: "#5E6370"
  android-muted-dark: "#B7BBC4"
  android-connection-strip-light: "#F7F8FA"
  android-connection-strip-dark: "#23262C"
  android-notification-muted-light: "#5E6370"
  android-notification-muted-dark: "#AEAEB2"
  mac-background-light: "#f7f5f1"
  mac-background-dark: "#1e1c19"
  mac-rail-light: "#efebe4"
  mac-rail-dark: "#141312"
  mac-tile-light: "#fbf9f6"
  mac-tile-dark: "#282622"
  mac-device-surface-light: "rgb(19% 21% 20%)"
  mac-device-surface-dark: "rgb(19% 20% 19%)"
  mac-device-ink: "rgb(97% 97% 97%)"
  mac-secondary-ink-light: "#615c54"
  mac-secondary-ink-dark: "#b1aca4"
  mac-caution-light: "rgb(62% 38% 14%)"
  mac-caution-dark: "rgb(86% 62% 34%)"
  mac-recording-light: "rgb(66% 24% 20%)"
  mac-recording-dark: "rgb(86% 42% 38%)"
typography:
  android-headline:
    fontFamily: "sans-serif-medium"
    fontSize: "26sp"
  android-home-title:
    fontFamily: "sans-serif-medium"
    fontSize: "24sp"
  android-page-title:
    fontFamily: "sans-serif-medium"
    fontSize: "22sp"
  android-group-title:
    fontFamily: "sans-serif-medium"
    fontSize: "20sp"
  android-body:
    fontSize: "16sp"
  android-caption:
    fontSize: "14sp"
  android-field-label:
    fontFamily: "sans-serif-medium"
    fontSize: "14sp"
  android-address:
    fontFamily: "monospace"
    fontSize: "13sp"
  android-micro:
    fontSize: "12sp"
  android-notification-title:
    fontFamily: "sans-serif-medium"
    fontSize: "16sp"
  android-notification-status:
    fontSize: "12sp"
  mac-device-title:
    fontFamily: "macOS system"
    fontSize: "28pt"
    fontWeight: 600
  mac-page-title:
    fontFamily: "macOS system"
    fontSize: "24pt"
    fontWeight: 600
  mac-subpage-title:
    fontFamily: "macOS system"
    fontSize: "18pt"
    fontWeight: 600
  mac-section-title:
    fontFamily: "macOS system"
    fontSize: "15pt"
    fontWeight: 600
  mac-body:
    fontFamily: "macOS system"
    fontSize: "13pt"
    fontWeight: 400
  mac-body-medium:
    fontFamily: "macOS system"
    fontSize: "13pt"
    fontWeight: 500
  mac-body-strong:
    fontFamily: "macOS system"
    fontSize: "13pt"
    fontWeight: 600
  mac-label:
    fontFamily: "macOS system"
    fontSize: "12pt"
    fontWeight: 500
  mac-caption:
    fontFamily: "macOS system"
    fontSize: "12pt"
    fontWeight: 400
  mac-micro:
    fontFamily: "macOS system"
    fontSize: "11pt"
    fontWeight: 400
  mac-micro-strong:
    fontFamily: "macOS system"
    fontSize: "11pt"
    fontWeight: 600
  mac-code:
    fontFamily: "macOS system monospaced"
    fontSize: "12pt"
  mac-code-address:
    fontFamily: "macOS system monospaced"
    fontSize: "13pt"
rounded:
  android-card: "16dp"
  android-control: "12dp"
  android-chip: "10dp"
  mac-xs: "6pt"
  mac-sm: "8pt"
  mac-md: "12pt"
  mac-lg: "14pt"
  mac-dialog: "16pt"
spacing:
  android-page-side: "18dp"
  android-card-gap: "12dp"
  android-card-pad: "16dp"
  android-dialog-pad: "20dp"
  mac-xxs: "4pt"
  mac-xs: "8pt"
  mac-sm: "12pt"
  mac-md: "16pt"
  mac-lg: "20pt"
  mac-xl: "24pt"
  mac-page-horizontal: "28pt"
  mac-popover-inset: "16pt"
components:
  android-card-light:
    backgroundColor: "{colors.android-card-light}"
    rounded: "{rounded.android-card}"
  android-card-dark:
    backgroundColor: "{colors.android-card-dark}"
    rounded: "{rounded.android-card}"
  android-primary-light:
    backgroundColor: "{colors.android-held-light}"
    textColor: "{colors.android-on-held-light}"
    typography: "{typography.android-body}"
  android-primary-dark:
    backgroundColor: "{colors.android-held-dark}"
    textColor: "{colors.android-on-held-dark}"
    typography: "{typography.android-body}"
  mac-device-group:
    rounded: "{rounded.mac-lg}"
  mac-device-header-light:
    backgroundColor: "{colors.mac-device-surface-light}"
    textColor: "{colors.mac-device-ink}"
    typography: "{typography.mac-device-title}"
  mac-device-header-dark:
    backgroundColor: "{colors.mac-device-surface-dark}"
    textColor: "{colors.mac-device-ink}"
    typography: "{typography.mac-device-title}"
  mac-action-strip-light:
    backgroundColor: "{colors.mac-tile-light}"
    padding: "{spacing.mac-xs}"
  mac-action-strip-dark:
    backgroundColor: "{colors.mac-tile-dark}"
    padding: "{spacing.mac-xs}"
  mac-action-tile:
    typography: "{typography.mac-body-medium}"
    padding: "{spacing.mac-xs}"
  mac-notification-banner:
    rounded: "{rounded.mac-md}"
    padding: "{spacing.mac-md}"
    width: "360pt"
  mac-notification-banner-icon:
    size: "42pt"
  mac-notification-banner-close:
    size: "24pt"
---

# Design System: 手机工位

## Overview

本记录提取 Android 应用与 Mac 主窗口、设置窗口和菜单栏控制中心已实现的原生界面。Android 用连接绿标识可用状态与主操作。Mac 在暖石色侧栏中选择任务，概览用石墨色背景突出当前设备和连接事实，赭色引出需要处理的问题。两端使用系统字体与明暗外观。尺寸分别使用 Android 的 dp/sp 与 macOS 的 pt。Mac 色值对应源码的 sRGB 分量，Android 颜色来自资源文件。

实现来源为 [Android 共用界面](lib/android/src/dev/phonestation/StationChrome.java)、[首页](lib/android/src/dev/phonestation/MainActivity.java)、[远程中继页](lib/android/src/dev/phonestation/RemoteRelayActivity.java)、[浅色资源](lib/android/res/values/colors.xml)、[深色资源](lib/android/res/values-night/colors.xml)，以及 [Mac 设计刻度](app/mac/StationDesign.swift)、[Mac 共用组件](app/mac/StationWidgets.swift)、[主窗口](app/mac/WorkstationView.swift)、[控制中心](app/mac/ControlCenter.swift)、[设置窗口](app/mac/SettingsView.swift)、[概览](app/mac/OverviewPage.swift)、[屏幕](app/mac/ScreenPage.swift)、[AI 接入](app/mac/McpPage.swift)、[远程中继页](app/mac/RemoteRelayPage.swift)、[连接页](app/mac/ConnectionPage.swift)。41 版补入 [常驻通知](lib/android/src/dev/phonestation/StationNotifications.java) 与 [通知布局](lib/android/res/layout/note_expanded.xml)。应用自身品牌图标、会话提醒与其他工具子页不在这次提取范围。

本页同时维护后续开发约束与当前组件实现。历次原生渲染、真实窗口和桌面材质验证见 [设计历史](docs/history/design.md)。通知横幅在 macOS 26 及以上使用原生 clear 玻璃，跨应用桌面合成效果另行验收。

## 开发约束

简化操作时仍要让核心能力清楚可见。以下保留后续容易回退的产品约束；具体组件沿用下文，功能与权限语义以 [功能开关](docs/features.md) 为准。

| 页面 | 职责 |
| --- | --- |
| Android 首页 | 连接概览、暂停／恢复，以及 MCP 服务、剪贴板、通知等核心入口；不堆配置，也不为精简隐藏核心能力 |
| 连接设置 | 管理本地／远程两种连接方式，按需查看诊断；不重复首页的大连接状态卡。局域网直连的开关放在本地连接里，不单独成节；它表示是否在私有地址上听已配对的手机，状态只写这条链路正在做什么 |
| MCP 服务 | 展示服务可用性、能力入口与接入方式；地址和技术说明按需展开 |
| 功能详情与设置 | 详情处理当前功能及缺项，设置集中低频偏好与完整功能管理 |
| Mac 控制中心 | 菜单栏一层快捷操作：连接摘要、三列两行六项快捷操作（投屏、截图、录屏、找手机、亮屏、Shell），以及进行中的停止；不放子页。六格与底栏「打开手机工位」「设置」「退出」悬停时铺 10% 主文字色圆角浅底，按下不透明度为 0.62；不可用的格子不铺这块底。键盘焦点是 2pt 强调色边线。第六格 Shell 在系统默认终端里打开 adb shell，暂时不能打开时变淡，悬停写明是哪一个终端。六项下面放一行「快捷命令」，悬停或点按会在面板旁展开，子菜单复用控制中心的底色、字号和行样式。命令输出留在面板内。面板不再单列「在终端中打开 shell」。右键菜单仍保留可打开的 shell。右键的「快捷命令」和多台手机时的「切换手机」使用系统子菜单。编辑命令从主窗口进入。麦克风不在这六格里，收音进行中仍可在「正在进行」里停止 |
| Mac 主窗口 | 左侧固定任务导航，依次为概览、屏幕、文件、接力、外设、AI 接入、命令与终端、活动记录、发现。当前项有浅底和加重文字。概览先显示设备、找手机和常用操作，再列当前任务与待处理事项。活动记录单独成页，不放在概览或 AI 接入。外设仅保留麦克风与摄像头，发现收纳灯光跟随声音等低频玩法。侧栏底部进入设置 |
| Mac 设置 | 独立窗口沿用左侧导航，依次为连接、手机能力与授权、通用、关于。工位配对、远程接入和远程访问范围从对应项进入 |

Mac 按任务组织主窗口，设置只放连接、授权和本机偏好。手机侧负责功能选择、授权和状态查看。两端统一概念与状态含义，不要求照搬布局。外设页在本地连接时直接提供会议摄像头启停及前后摄选择。文件页离开后再回来，先显示这台手机上次的目录和回收站：这两份结果超过 30 秒才在背后更新。换一台手机或另一个网关不共用这些结果。应用完全开源免费，不设付费拦截。

- **连接方式、服务和能力分开。** 本地／远程是连接方式，MCP 是服务，文件、命令、屏幕等是能力。不要再用含糊的分组混放；本地 MCP 与远程接入独立选择，启用远程不顺带开启本地，关闭本地不打断仍在使用的远程客户端。
- **开关表示选择，状态表示事实。** 缺权限保留开启选择并给出处理入口；保存成功不等于连接成功，服务运行不等于功能可用。整体暂停／关闭优先于旧在线缓存；仅远程运行也要计入 MCP 可用状态。
- **聚合状态覆盖完整对象。** 通知入口同时考虑两个方向，MCP 同时考虑两种接入；一个正常项不能掩盖另一个故障。未使用的功能不报错，正常等待 Mac 与需要处理的缺项分开显示；同一原因不重复报警。
- **一个控制只表达一件事。** 分组级开关随标题放在右侧，省去重复开关行；独立子功能保持独立。页面重组保留原有选择、授权和恢复语义，不增加作用重叠的总开关，不用开关联动掩盖依赖关系。
- **正常时收起说明，异常时给出下一步。** 低频配置、诊断和长说明按需展开；当前阻塞、保存反馈和正在执行的操作保持可见。提示直接进入对应功能、权限或接入页，返回后刷新状态，不自动补执行旧操作。
- **入口迁移要完整。** 同时维护首页、深链、通知入口、缺项跳转、返回路径及用户文档。返回实际上一层，不固定跳回首页；连接图标保留短文字状态，不能只靠高亮表达含义。

改动时按 [界面改动验收](docs/validation.md#界面改动验收) 选择相关情形核对。逐页场景、实得和未测原因记在 [界面验收](docs/ui-acceptance.md)。窗口、读屏或真机证据缺失时，对应发布保持冻结。这里维护长期规则；版本、安装摘要与实际验收结果留在历史和发布回执中。

## Colors

### Language and appearance

Android 与 Mac 的设置页集中管理本端语言与外观，分别提供跟随系统、中文／English，以及跟随系统、浅色／深色。默认跟随系统；中文系统显示中文，其他系统语言回退英文。手动选择持久保存，不联动服务或权限。英文文案允许换行，不以固定文字宽度截断操作名。显示词典位于 [中英词典](app/i18n/en.json)，只在呈现应用文案时翻译，状态判断、工具字段与用户内容继续使用原值。

### Primary

Android 的 `android-held-*` 用于已连接、已开启、成功反馈及表单主按钮，`android-on-held-*` 是主按钮文字。Mac 的 `StationPalette.connected` 采用 SwiftUI 的中性主文字色 `Color.primary`。连接状态写明「已连接」及实际通道，概览的设备连线同时变为实线。

### Secondary

`android-waiting-*` 与 `mac-caution-*` 表示等待、提醒或需要注意的状态。`android-error-*` 表示手机表单错误；`mac-recording-*` 同时用于录屏操作与远程表单错误、清除配置文字。它们是语义状态色。

### Neutral

Android 的 `android-page-*`、`android-card-*` 与 `android-well-*` 分别用于页面底、分组卡片和图标底托/禁用主按钮；`android-muted-*` 用于说明、字段提示与非在线状态。地址框使用页面底色。细分隔线使用资源 `hairline`，保留其 Android alpha 语义。

Mac 的 `mac-background-*` 是工作区底色，`mac-rail-*` 是较深的侧栏底色，`mac-tile-*` 用于常用操作条与弹窗。设备信息用 `mac-device-surface-*` 衬托浅色文字和连线。待处理说明、活动来源、结果和时间使用 `mac-secondary-ink-*`。其余语义文字、键盘焦点、输入框与开关由系统着色。Android 正文色解析主题的 `textColorPrimary`，输入框底线、次按钮及点击涟漪也来自当前系统主题。

## Typography

### Mac 字号刻度（`StationType`）

Mac 端所有可读文字统一由 [Mac 设计刻度](app/mac/StationDesign.swift) 中的 `StationType` 与 `.stationText(_:)` 驱动，全部随 `stationTextFactor` 缩放，不再混用散落的 `.font(.subheadline/.caption/...)` 或一次性点号。同一视觉角色在整个应用复用同一字号和字重：

| 角色（`StationType`） | 字号 / 字重 | 字体 | 适用范围 |
| --- | --- | --- | --- |
| `deviceTitle` | 28pt semibold | 系统默认 | 概览石墨设备卡手机名 |
| `pageTitle` | 24pt semibold | 系统默认 | 主窗口与设置根页标题 |
| `subpageTitle` | 18pt semibold | 系统默认 | 嵌套子页标题（命令编辑、远程接入、工位配对、远程访问范围）与 AI 接入两路标题 |
| `sectionTitle` | 15pt semibold | 系统默认 | 概览分组标题、弹窗标题、控制中心头部、空状态主标题、侧栏标题、关于页应用名、横幅标题 |
| `body` / `bodyMedium` / `bodyStrong` | 13pt regular / medium / semibold | 系统默认 | 正文、列表行名、输入框、说明（regular）；侧栏未选中项、常用操作块、快捷命令、次要按钮（medium）；侧栏当前项、面板头、主按钮、卡片主标（semibold） |
| `label` / `caption` | 12pt medium / regular | 系统默认 | 分组小标、表单字段标签、紧凑按钮、头部状态胶囊、横幅来源（medium）；副标题、辅助说明、时间与元数据、返回链接、操作反馈、右侧状态值（regular） |
| `micro` / `microStrong` | 11pt regular / semibold | 系统默认 | 控制中心六格标签、舞台角标说明、缩略图时间与悬停预览说明（regular）；录屏计时、缩略图类型角标（semibold） |
| `code` / `codeAddress` | 12pt / 13pt regular | 系统等宽 | 命令参数、输出、回执与安装编号、局域网地址（12pt）；AI 接入地址区网关与 MT 地址（13pt） |

电量、录屏计时、文件大小与活动时间附加 `.monospacedDigit()`。通知横幅应用名使用 `label`（12pt medium，带「· 手机」来源、限一行），标题使用 `sectionTitle`（15pt semibold、限两行），正文使用 `body`（13pt regular、限三行、额外行距 2pt）；空标题回退应用名，空正文不保留正文行。

### Android 字号刻度（`StationChrome.Metrics`）

Android 应用内非系统绘制界面统一使用 `StationChrome.Metrics` 的 sp 刻度（首页连接主标题另由 `HomeHeroLayout` 在 `24sp` / `22sp` 间按宽度适配），随系统字号设置缩放，不再散写 15sp 或非等宽 13sp：

| 常量（`StationChrome.Metrics`） | 字号 / 字体 | 适用范围 |
| --- | --- | --- |
| `heroSp` | 26sp `sans-serif-medium` | 首页主连接标题（`MainActivity`） |
| `pageTitleSp` | 22sp `sans-serif-medium` | 顶栏标题与返回栏标题 |
| `titleSp` | 20sp `sans-serif-medium` | 分组卡片标题、应用弹窗标题、找手机停铃卡片标题、侧栏标题 |
| `bodySp` | 16sp 系统默认 / `sans-serif-medium` | 列表主标题、输入框、主按钮与弹窗按钮、空状态正文、常驻通知标题 |
| `captionSp` | 14sp 系统默认 / `sans-serif-medium` | 副标题、右侧状态值、说明段落、字段标签、分组小标、次要文字按钮、连接检查行 |
| `codeSp` | 13sp `monospace` | 局域网与 MCP 地址芯片 |
| `microSp` | 12sp 系统默认 | 底部导航标签、共享提示副行、常驻通知状态项 |

说明行距倍数为 1.2，通知说明为 1.25；系统权限框与投屏确认等系统 UI 保持系统样式不变。

## Layout

### Mac 间距与尺寸节奏（`StationSpace` / `StationMetrics`）

Mac 端全应用采用 4pt 间距网格，集中在 [Mac 设计刻度](app/mac/StationDesign.swift)：

- **间距刻度（`StationSpace`）**：`xxs` 4pt、`xs` 8pt、`sm` 12pt、`md` 16pt、`lg` 20pt、`xl` 24pt、`pageHorizontal` 28pt。
- **统一页边与分组节奏**：主窗口与设置窗口的所有根页、嵌套子页（含命令编辑、工位配对、远程接入、远程访问范围及 AI 接入）共用 `pageHorizontal`（28pt）左右页边；根页顶部内容从 4pt 起，底部留 24pt；分组之间在概览用 `xl`（24pt），常规设置与功能页用 `md`（16pt），组标题与内容间隔 `xs`（8pt）。菜单栏控制中心与快捷命令弹出层使用 16pt 内边距。
- **结构高度与对齐（`StationMetrics`）**：侧栏宽 208–256pt、导航项最小高 32pt；标准列表行（`connectionRow` / `navigationRow` / `toggleRow` / 能力与授权行）最小高 40pt、图标列宽 20pt、行内副标题缩进 32pt（`rowSubtitleLeading`）、行外对齐正文列缩进 44pt（`rowInsetLeading`）；常用操作块与控制中心快捷命令行最小高 36pt；控制中心六格最小高 52pt；高对比主/次按钮（`StationActionButton`）高 32pt（紧凑态 28pt）；搜索栏高 24pt；弹窗最宽 328pt、选项高 44pt、按钮高 40pt；通知横幅宽 360pt、最小高 94pt。
- **分隔线**：列表内统一使用满宽 `StationRows.groupDivider`（8% 主文字色 1pt 横线），不再在各页另加局部水平缩进；左右分栏（屏幕、AI 接入、文件三栏）共用 `StationRows.verticalDivider`（8% 主文字色 1pt 纵线）。

Mac 主窗口最小 900×560pt，独立设置窗口最小 760×520pt。两者都把原生窗口按钮留在暖石色侧栏上方，任务列表可单独滚动，主窗口的「设置」固定在侧栏底部。概览从设备信息和共用操作条开始；字号比例超过 1.25 时四个操作排成两列并收起连接插图，超过 1.75 时排成单列。

菜单栏控制中心宽 360pt，高度随内容，放连接摘要、三列两行快捷操作（投屏、截图、录屏、找手机、亮屏、Shell）、一行「快捷命令」（悬停或点按展开）、进行中的任务和最多四张最近画面。六格圆角 12pt（`StationRadius.md`），快捷命令行与底栏文字按钮圆角 8pt（`StationRadius.sm`）；这几处悬停都是 10% 主文字色，菜单栏面板不是 key window 时六格和底栏的悬停仍然出现。AI 接入只保留 MCP，配置手机工位和 MT 管理器两路；内容区至少 680pt 且字号比例不超过 1.25 时左右并列，中间用 `StationRows.verticalDivider` 隔开，否则上下排列。每路用一块圆角 14pt 的 `stageWell` 地址区承载网关地址或 MT 地址（13pt 等宽）。能力与授权进入功能分组。连接页在设置里按本地／远程管理，配对码说明与连接检查默认收起；尚未配对且无线连接失败时直接显示二维码并暂停自动重连。没有打开的窗口时回到菜单栏，通用里的「始终显示在 Dock」让关闭窗口后仍留在 Dock。

通知横幅在指针所在屏幕的可用区域右上方纵向排列，正常宽度 360pt、内边距 16pt（`StationSpace.md`）；窄屏按 `min(360, max(240, visible.width - 32))` 调整宽度；顶部与右侧分别留 12pt、16pt，横幅间隔 8pt，高度随内容增长且最小为 94pt。图标（42pt）、文字和关闭按钮（24pt）顶对齐，列间距 12pt，文字组内间距 4pt。超出可用屏幕底部的横幅不显示。

共享剪贴板沿用两端现有单列布局。Android 依次排列共享设置、同步状态和默认收起的使用说明；Mac 在开关组下排列状态与使用说明，不再为正文预览固定高度。

Mac 已配置的远程页默认只显示连接概览，滚动区域最高为 160pt 并随内容收拢；点「修改连接配置」展开表单。首次配置直接显示表单。仅配置 Mac 时滚动区域最高为 316pt，勾选「同时配置手机」后为 400pt。保存区以 `StationRows.groupDivider` 隔开并固定在滚动区域下方，沿用 28pt 水平页边，错误先于保存按钮排列并随内容换行。远程访问范围页同样复用 `StationPageScroll` 与 28pt 页边。Android 远程页依次为连接概览、配置卡片、电脑端说明，错误/保存结果在配置说明之后、保存按钮之前。

### Android 间距与行高节奏

Android 是充满视口的单列 `ScrollView`，内容宽度随可用窗口伸缩，卡片高度随内容增长。共用列上边距为 8dp、底部为 28dp，页边 18dp（`Metrics.pagePad`），卡片间距 12dp（`Metrics.cardGap`），卡片内边距 16dp（`Metrics.cardPad`），弹窗内边距 20dp（`Metrics.dialogPad`）。只读状态行与检查行最小高度为 48dp（`Metrics.factMin`），返回热区与输入/次要按钮最小高度 48dp（`Metrics.touch`），主操作按钮与弹窗选项 52dp（`Metrics.primaryButton`），标准可操作行与提醒条 56dp（`Metrics.rowMin`），首页/能力无框行 60dp（`Metrics.listRowMin`），活动记录双行项与共享警报行 68dp（`Metrics.tallRowMin`）。系统栏、刘海与键盘 Insets 留在滚动容器的边距中，底部取系统栏与键盘的较大值。

## Elevation & Depth

Android 浅色卡片使用原生 elevation，源码设定为 `dp(1) + density × 0.5`（约 1.5dp，首项经过像素取整）；深色卡片不设置该 elevation，靠页面底、卡片底和图标底托的色差形成层级。系统按钮、输入框的深度效果由平台主题决定。

Mac 概览用一圈 9% 主文字色细线围合石墨色设备区与操作条。一般列表直接排在页面上，`groupDivider` 用 8% 主文字色绘制 1pt 分隔线。侧栏当前项用 8.5% 主文字色铺底，问题行用 7% 赭色铺底。原生系统控件沿用 macOS 的表面效果。

通知横幅由非激活 `NSPanel` 承载。macOS 26 及以上由原生 `NSGlassEffectView` 直接承载窗口内容根，使用 clear 样式和默认完整 alpha，透明 `NSHostingView` 嵌入其 `contentView`；玻璃下方没有 `NSVisualEffectView`，也没有 0.24 alpha 装饰或自绘白色渐变高光。macOS 14–25 保留 `.popover` 的 `NSVisualEffectView`、behindWindow、active 状态与圆角 `maskImage`，宿主内容另行裁剪；旧系统回退与原生玻璃都使用系统窗口阴影。App 运行目标是 macOS 14。当前源码符合原生玻璃方向，child-panel 受控合成只证明相同背景下的材质差异；独立跨应用桌面效果仍待有效捕获与用户验收。

## Shapes

Android 收敛为三档圆角：`cardRadius` 16dp（分组卡片 `bg_card.xml`、应用弹窗、找手机停铃卡片、首页主按钮与共享容器）、`controlRadius` 12dp（首页副操作 `bg_home_action.xml`、通知条、提醒条、弹窗按钮与选项、停铃按钮、提示音选中底）、`chipRadius` 10dp（36dp 图标底托、地址框与共享停止按钮）。首页连接图标底托是直径 48dp 的圆形；可操作行图标底托内图标 20dp，只读事实行没有底托。返回图标 22dp，导航箭头 18dp。按钮与输入框形状来自系统主题。

Mac 全应用统一使用连续圆角（`.continuous`），由 `StationRadius` 收敛为五档：`xs` 6pt（微标签、小按钮、列表小控件与返回悬停）、`sm` 8pt（侧栏选中、列表悬停底、主/次按钮、二维码、问题行、弹出菜单按钮）、`md` 12pt（控制中心六格、屏幕工具条、文件面卡片、通知横幅、缩略图卡片、代码输出框）、`lg` 14pt（概览设备卡、屏幕舞台凹槽、AI 接入地址区）、`dialog` 16pt（应用弹窗）。表单输入框采用系统 `.roundedBorder`。

通知横幅在 macOS 26 及以上由 `NSGlassEffectView.cornerRadius` 使用 `StationRadius.md`（12pt）圆角；macOS 14–25 用可拉伸 alpha `maskImage` 定义材质和窗口阴影的轮廓，透明宿主层单独裁剪。应用图标与关闭按钮分别使用 42pt 与 24pt；应用图标按原始比例适配，没有新增图标底托或项目绘制的图标外框。

## Components

### Android 分组、状态行与导航

`StationChrome.card()` 提供全宽卡片。`fact()` 与 `valueRow()` 展示只读状态；`switchRow()` 使用原生 `Switch`，整行可触发切换，并将文本关联到开关供辅助功能读取；`linkRow()` 使用图标底托、文字、右侧状态和箭头表达可进入的设置。可点击行的 ripple 来自系统主题，图标不作为重复的辅助功能元素。

通知页的「手机通知 → Mac」与「电脑提醒 → 手机」使用 `groupSwitch()`，总开关位于卡片标题右侧，省去重复的独立开关行。标题保持分组标题字号并可换行，原生开关保留至少 48×48dp 的点击范围和完整功能名供辅助功能读取；应用选择、实际状态和提醒细项位于标题下方。正常权限和完整规则进入默认收起的「使用说明与权限」；缺项仍在对应方向下直接给出处理入口，保存反馈紧邻开关。

Android 首页展示连接概览，以及 MCP 服务、共享剪贴板、通知三个核心入口。MCP 副标题说明文件、命令、屏幕与手机控制；右侧服务摘要合并本地与远程状态，不把服务运行等同于功能权限就绪。顶栏使用 48×48dp 原生齿轮按钮进入设置，保留「设置」辅助功能名称和长按提示，不再使用侧栏。连接概览保留整体连接标题，下方以图标和短标签分别显示本地与远程通道，真实在线时使用状态绿，断开时使用灰色带斜线图标，确认中的远程通道有等待色图标和文字状态；本地类型按实际通道显示无线、USB 或本地，不把无线调试开关当成连接事实。

连接卡片下方提供「连接设置」与「暂停／恢复使用」两枚等宽原生按钮，使用 `well` 浅底、12dp 圆角、20dp 功能图标及系统点击涟漪，至少 48dp 高。大字号或不足 340dp 的窄屏会把通道指示与操作改为纵向排列。暂停保留选择与配置，不关闭系统无线调试；保存期间禁用按钮并显示进度。协同行将名称、使用说明和实际同步状态放在同一行组，状态不以开关选择代替。

连接设置 `ConnectionActivity` 不重复首页的连接概览，按「本地连接」「远程连接」呈现。本地组管理无线调试和自动保持，并显示只读 USB 调试状态；远程组展示带状态的远程接入入口。底部「连接检查」默认收起，展开后逐项显示 Wi-Fi 网络、本地电脑实际连接、本地 MCP、远程通道与调试写入权限，并提供 MCP 与权限检查入口。检查项不把调试开关等同于电脑连接，大字号或不足 340dp 的窄屏使用上下排列；折叠状态随页面重建恢复。

MCP 服务页 `McpHelpActivity` 从首页直接进入，上方用紧凑状态行区分运行中、部分可用、连接中、需设置、未开启与已暂停。状态由 `McpStatus` 合并本地监听、远程配置与实时连接；总开关关闭优先于延迟到达的在线事实。能力按文件访问、命令与安装、屏幕与手机控制分组，点击进入仅含该组的功能管理，保留缺权限的直接处理入口。接入方式中管理本地 MCP，远程连接独立配置；关闭本地监听不重启已运行的远程客户端。保存反馈紧邻开关，失败不伪报成功，暂停中明确恢复后生效。地址和长说明默认折叠，令牌不显示。原有 `EXTRA_PAGE=mcp` 及剪贴板、通知、权限处理入口统一打开此页。

设置页保留完整功能管理、权限与检查、远程访问范围、连接设置和关于。单项功能选择独立保存；页面分组不会扩大功能或远程授权范围。

### Android 常驻通知

保留系统通知外壳、应用标识、展开按钮和点击主体打开首页的行为。收起时使用 16sp medium 的连接标题与 12sp 补充；补充优先显示当前问题，另一路在线不能掩盖已选择通道的异常或确认状态。超过 1.3 倍字号时，收起区改用系统标题／正文模板，避免把两行自定义内容硬塞进受限高度。

展开后标题独占一行区域，下方两列分别显示本地与远程连接，再用一行两列显示 MCP 实际状态和自动保持选择。每格使用 16dp 图标，文字与图标隔 6dp；12sp 名称和 12sp medium 状态上下排列，隔 2dp，不再挤在三个等宽的短句中。两行间隔 10dp，列间隔 12dp，底部留 8dp；文字随可用宽度换行，图标没有底托或背景。本地按实际通道显示无线、USB 或本地，不把无线调试开启当成连接。未使用的远程与关闭的功能使用次要色；在线图标使用连接绿，确认／缺项使用提示色，自动保持已开启仍使用中性色。

MCP 复用首页的本地／远程服务汇总，区分运行中、部分可用、连接中、需设置、未开启和暂停。自动保持显示已开启／已关闭的选择，恢复问题单列在底部；问题不覆盖仍在线的连接标题。手动处理项提供原生通知操作，进入 MCP、连接、权限或系统 Wi-Fi 设置；自动恢复和退避不添加无用按钮，不显示倒计时。每格辅助功能使用完整名称和实际状态。系统主题、字号或密度改变时重新发布同一条通知刷新外观，不因纯外观变化叫回已划掉的通知。旧版实机结果见 [41 版验证](docs/history/android.md#41-版状态条与常驻通知验证)，本次代码与待验收边界见 [68 版验证](docs/history/android.md#68-版常驻通知分层)。

页面保持原生系统返回、滚动与系统栏避让。首页设置与连接操作保留最小 48dp 的点击范围；开关和导航标签允许两行。首页权限问题保留可点击处理入口。旧侧栏的手势验证留在 [设计历史](docs/history/design.md)，不作为当前导航规则。

### Android 字段、操作与反馈

`field()` 提供显式标签与原生单行 `EditText`。地址/指纹使用 URI 输入类型，令牌使用密码输入类型，已有令牌不回填；字段按地址、指纹、令牌顺序前进，令牌的键盘完成动作提交。`action()` 使用原生 `Button`，主按钮取状态绿与对应前景色，禁用主按钮取 `well` 与 `muted`；次按钮沿用系统主题。

远程页显示「未配置」「已关闭」「已连接」「连接中」。保存期间字段与操作禁用，主按钮显示「正在保存…」；成功后清空令牌字段并显示连接结果说明。错误用错误色、成功用连接色，并作为 polite live region。清除配置通过下述应用确认弹窗。

### 两端应用弹窗

语言、主题与应用自己的选择、权限提示和清除确认复用 `StationDialog`（Android）与 `StationDialogSurface`（Mac）。弹窗使用当前卡片底色、16dp/pt 圆角、功能图标、清楚的标题与按钮层级；选中项同时显示连接绿边线与勾选，普通操作使用连接绿，清除操作使用错误红。内容跟随本端语言和外观，原有立即选择、保存失败反馈与确认后执行的语义保留。系统授权页仍由系统流程处理。

Android 在原生 `Dialog` 窗口里绘制应用面板，最大宽度 480dp，左右至少留 16dp；内边距 20dp，选择项至少高 52dp，按钮至少高 48dp。整体滚动高度受当前窗口与系统栏可用区域限制，长文案和放大字体下仍能到达取消及确认。返回或点遮罩取消，Activity 销毁时清理弹窗，选项使用 `CheckedTextView` 提供读屏的勾选语义。

Mac 弹窗盖在当前打开的主窗口、设置窗口或 360pt 控制中心上，卡片最宽 328pt，内边距 20pt，选择项至少高 44pt；遮罩期间禁用并从辅助功能中隐藏底层页面，表单草稿不因弹窗出现而重建。选择项有勾选和键盘焦点边线；Escape 先取消弹窗，清除确认初始焦点为取消。点击遮罩取消。关闭窗口、收起控制中心或切换该窗口的页面时清理弹窗状态。

### Android 找手机停铃卡片

响铃时在底部出现一张 16dp 圆角卡片。卡片底色取本端浅色／深色主题，约 92% 不透明，文字与按钮保持实色。上方用响铃图标、标题和实际剩余秒数交代发生了什么，下方是通栏的 56dp 高「停止响铃」按钮，使用现有主操作色。卡片左右各留 18dp，最大宽度为 480dp。文案按系统字号换行，底部避让系统栏和键盘。读屏能找到标题和按钮，秒数变化保持静默。

应用内卡片附在当前内容区，位于底部导航上方，卡片外仍能操作页面。跨应用使用同一卡片的小窗口。首显时轻微上移淡入，应用内停铃快速淡出，跨应用停铃即时释放窗口。系统关闭动画时直接显示或收起。息屏或锁屏时用系统通知提供停铃动作。授权入口与停止语义见 [响铃找手机](docs/notify.md#响铃找手机)。

### Android 共享剪贴板

50 版与 Mac 0.1.0 (10) 将共享页改为自动同步状态页。手机首页的共享剪贴板入口复用 `statusLinkRow()`；侧栏移除重复入口。详情页在「自动同步」标题右侧提供共享开关，并保留独立的 Mac 图片存入相册选项。下方显示同步状态及必要的权限／接入处理入口；旧版或 MCP 的暂停模式显示恢复按钮。「使用说明与权限」默认收起，包含 Mac 连接状态、首次连接重新复制、图片限制与隐私说明。两端剪贴板正文与手动复制按钮已移除，页面打开不额外读取系统剪贴板。

Mac 共享页沿用页头、开关行与分组：一个共享开关、一组同步状态，以及使用与隐私说明。Mac 同步就绪使用中性主文字色；依赖阻塞使用提醒色，并提供手机权限入口。只有实际完成同步才显示最近方向和时间，空闲心跳与首次核对不更新。关闭共享后不读取 Mac 剪贴板。此轮没有新增配色、字号或组件世界。

### Mac 分组、导航与操作块

`elevatedGroup()` 只把一组拉满宽度，不再铺底色、圆角和边线。行与行用 `groupDivider`。`StationRows.navigationRow()` 使用 SF Symbols、可选辅助文字和右箭头。只有嵌套页显示返回：主窗口的命令编辑，设置里的工位配对、远程接入和远程访问范围。页头上方为 12pt 的「左箭头＋实际上一页名称」，下方为静态标题。返回入口默认无底色，悬停复用 `HoverWash`，键盘焦点显示强调色边线，按下复用 `PressFadeStyle`；标题和空白不响应点击。返回入口的悬停说明与辅助功能名称指出实际目标，标题提供 heading 语义并允许换行。侧栏项用于切换任务。当前项带选中语义，键盘焦点使用 2pt 系统强调色描边。`ActionTile` 是符号在左、文字在右的一行；启用时只给符号上语义色。操作不可用且未在进行时，操作块的不透明度为 0.55。自定义按钮按下时不透明度为 0.62，hover 为系统 label 色 6% 的填充。控制中心的六格、快捷命令行和底栏文字按钮用 10% 主文字色，因为这些格子平时没有底。

概览在石墨色设备区显示手机名、已确认通道、已知电量，并提供「连接设置 / 查看恢复方法」与「找手机 / 停止响铃」轻量胶囊操作（大字号时自动纵向排布，悬停说明静音也响、临时最大音量及 30 秒上限）。仅局域网直连也显示已连接。暂停时设备区给出恢复入口，离线时进入连接设置。下方的投屏、截图和录屏按各自能力启用，文件传送打开文件工作区。进行中的录屏、收音、传送和响铃按实际状态出现。页内投屏离开屏幕页后，概览和控制中心的进行中列表提供查看画面和关闭投屏。需要处理的权限直接进入对应设置。开关沿用原生 small switch，不可操作行整体不透明度为 0.4。手机显示独立找手机通知，含停止动作，沿用本端语言。

屏幕页在内容区至少 660pt、且字号比例不超过 1.25 时左右分栏（中间用 1pt 纵分隔线隔开），否则改为上下单列。左侧上方为圆角 14pt、微沉底色 `stageWell` 与 8% 主色细描边的舞台凹槽，中央以 9:19.2 真实比例极简手机机身轮廓承接未投屏、连接中与页内实时画面，使启动前后的视觉主体原地切换；舞台右上角以轻量「安全界面保护」弹窗说明替代居中长文案，左上角按实际状态显示录屏计时或通道胶囊。未投屏时屏幕内仅保留设备名、一行路径状态与高对比中性主按钮「开始投屏」，不再在下方工具条重复摆放；已暂停、功能关闭或无连接时在屏幕内用提醒色说明原因并直达对应设置。独立小窗或外部 scrcpy 运行时以双层窗口示意与操作卡替代机身。下方为独立的圆角 12pt `tile` 无框工具条，采用与概览一致的图标＋短标签＋悬停柔和底色：未投屏时放置「截取画面」「开始录屏」「保持亮屏」，投屏中切换为返回/主页/最近任务（原生双向输入可用时）、截图、录屏、亮屏（窄宽时自动拆成两行）、弹出小窗与关闭。本地 adb 在线且随包 `scrcpy-server-4.1` 就绪时，经 `station screen` 本地原生画面桥在页内直接呈现并支持双向操控；原生画面弹出独立窗口或收回本页不断流、不打断录屏。关闭主窗口时，页内投屏若正在录屏则弹出独立窗口，否则停止；已独立或走外部 scrcpy 的投屏保持运行。控制中心、状态栏菜单和概览上的投屏仍直接使用独立窗口。右侧「最近捕获」标题与「目录」按钮同行，最多 20 项、两列 3:4 缩略图卡片，悬停显示复制与 Finder 操作，支持筛选、点击预览与拖出 App；空状态以虚线凹槽居中引导并提供「立即截一张」。控制中心仍只显示最近 4 张。这些布局和本地原生桥还没有在真机上完成点击验收。

外设页只保留「手机工位麦克风」与「摄像头」，采用统一的左侧图标、标题/状态副标题与右侧操作按钮结构，中间用分组分隔线隔开。「手机工位麦克风」显示等待、正在使用或连接阻塞；音频组件就绪后才在麦克风标题下方、与标题同一列展示「收音内容」：两项单选，各自带一句说明，不使用铺满内容宽度的分段条，以免被看成页面切换。摄像头在本地连接时提供前后摄选择、启动和停止。使用中可以改选另一侧镜头，虚拟摄像头保持打开，画面会空一小段。只有远程在线且没有本地序列号时，两行都改成「远程时不可用」，图标用次要色，不再提供收音内容、镜头、启动或连接设置。本地和远程都没有时仍写本地连接说明，同样不摆这些控件。已暂停时沿用暂停文案。麦克风正在采集时保留正在使用的状态。本地序列号还在时，收音模式、镜头和启停保持原样。启动中、切换中、停止中以及缺少连接或 OBS 时给出相应状态。摄像头或麦克风使用时，控制中心提供停止。收音时使用连接色的实心麦克风图标，阻塞项使用提醒色并提供对应处理或重试入口。手机在「功能管理 → 本地无线调试」显示共享开关和按语义着色的实际使用状态（使用中为连接绿、等待为次要灰、缺无线或静音为提醒色），缺无线时直达设置里的连接；正在收音时，手机首页概览与独立状态通知同时提示「麦克风正在使用」并提供「停止共享」按钮。Mac 界面已移除普通手电筒开关（底层驱动保留供脚本和灯光跟随声音使用），「灯光跟随声音」及缺失「系统录音」权限时的直达按钮归入侧栏末尾的「发现」页。

文件页复用 `LibraryWorkspace` 的统一卡片面（`StationPalette.tile`、12pt 圆角与 10% 细描边）、24pt 等高搜索栏与连接／错误空状态。文件页不因连接变化重建：有目录缓存时先画出上次名单，再在背后核对；没有缓存才等待。手机掉线时保留上次结果并标明「未连接」，不闪成空白。文件页用三段式切换「手机存储 / Mac 收件夹 / 最近删除」：手机存储采用无斑马纹可排序列表。面包屑从「手机存储」起每一级都能点。不在存储根时，列表第一行是「...」，双击或回车回到上一级；这一行不计入项目数，也不能重命名、移动或移入回收站。搜索只匹配当前文件夹。双击文件夹进入，双击图片在应用里预览，双击其他文件在已挂上的访达卷里显示，卷不在时送到 Mac 再打开。选中普通文件时，底栏主操作是打开、送到 Mac、重命名、移动与移入回收站；复制留在右键。手机存储工具栏在面包屑和搜索右侧依次是「发送到手机」「安装 APK」「新建文件夹」「刷新」和显示或隐藏点开头项目的开关；内容区窄于约 860pt 时「发送到手机」和「安装 APK」只留图标。路径旁是「下载」「相机」「截图」「微信」，点一下打开共享存储里的对应目录；目录不在时沿用文件列表的错误。双击图片仍在页内预览。把本地 `.apk` 拖进手机存储会安装，其他文件仍按原来的复制或移动传送。手机里的 `.apk` 可以右键「安装到手机」，不再上传一遍。控制中心拖入仍是普通传送。没有省略号菜单，也没有「在访达中打开手机存储」。Mac 收件夹上的「在访达中打开」仍打开本机收件夹。多选可以一起拖，也能一起送到 Mac 或移入回收站。进度和报错在名单与底栏之间，不盖住这些按钮。拖出到访达或桌面会下载到落下的位置。从访达拖进「手机存储」的当前目录或文件夹是复制，Mac 上的原文件还在；按住 Command 是移动，上传核对成功后才删掉 Mac 上的原文件。拖到文件夹上放进那个文件夹，拖到文件上或名单空白处放进当前目录，落下的目标会高亮。手机列表内部拖动仍是在手机上移动。「Mac 收件夹」里拖到另一个文件夹默认是同卷移动，按住 Option 是复制。从收件夹拖到手机目录默认复制，按住 Command 是移动。从手机列表拖到收件夹默认复制到 Mac，按住 Command 是移动，手机上的那份进回收站。一次可以拖多个，一个失败不取消其余的，结束时列出没完成的名字。这些拖放走文件读写通道。控制中心拖入和「发送到手机」仍排队走 `/v2/share`。访达卷是本机 `127.0.0.1` 上的 WebDAV，由应用挂载，卷名用手机名；不用 macFUSE，也不另装系统扩展。`.DS_Store`、`._` 和临时下载名不写回手机。卷不可用时文件页仍能单独工作。文件页拖放已在装好的 Mac 0.1.0 (86) 上用临时文件拖过，见[验证记录](docs/history/validation.md#2026-12-13-文件页拖放)。「最近删除」是文件页的第三段。空的时候写「删除的文件可以在这里恢复到原位置。」

### Mac 活动记录

活动记录是侧栏里单独的一页，放在「命令与终端」之后、「发现」之前。概览和 AI 接入不再嵌入这份列表。页内列出操作、来源、结果和时间；点开一项只按原回执编号查询，不重新执行。未连接、读取中、没有操作回执和读取失败各自说明原因。列表直接排在页面上，行间用分隔线。这一页随 Mac 0.1.0 (74) 装上，Mac 0.1.0 (75) 仍包含它，侧栏和页面没有点击验收。

### Mac 命令与终端

命令页分成「已保存的命令」和「交互终端」。页顶只留当前通道：本地 adb，或远程 shell 的 15 秒限制；不能执行时显示原因和处理入口，同一原因不在每一行重复。点一行执行，铅笔进入编辑，右键上移、下移或复制参数。最近一次输出贴在对应命令下面，可以复制；对不上任何命令的说明单独留下。还没有命令时，组内直接给出新建。编辑页默认收起参数说明，并在字段下显示这条命令实际会怎么执行。删除仍然只在编辑页。菜单栏控制中心不进入编辑。六格下面放一行「快捷命令」，悬停或点按会在原行旁展开已保存命令。子菜单跟随浅深色和字号，列表较长时滚动。光标移开后收起，也可以用 Esc 先关子菜单。Shell 在六格里，命令输出留在面板内。右键菜单用系统子菜单展开命令，并保留可打开的 shell。完整列表与编辑从主窗口侧栏进入。

### Mac 共享剪贴板

接力页用分段选择「剪贴板」和「通知」，各自沿用 `toggleRow()` 与 `elevatedGroup()`。剪贴板只有一个共享开关，开启时自动同步；未连接 MCP 时显示说明和原生主按钮「连接 MCP 服务」。状态组显示同步就绪、暂停或具体依赖阻塞，有必要时提供权限处理或恢复自动同步按钮。最近同步的方向和时间使用 `StationType.caption`（时间使用等宽数字），反馈沿用 `feedbackBanner()`，底部说明沿用 `StationType.body` / `StationType.caption` 与次要文字色；不再展示两端正文与手动复制按钮。接力是这一页的根，不额外显示返回。

### Mac 字段、通道与配置反馈

AI 接入不展示通道状态，也不放连接设置入口。已选择接入的真实状态在设置「连接」：仅远程运行仍计为可用，暂停和关闭覆盖旧在线事实。通道详情在「连接检查」中展开，使用文字配合状态色。

两路直接显示，不折叠，标题用 18pt。手机工位标题右侧是事实和开关：事实分别写未启动、正在打开、等待手机、可用、正在停止或已暂停；开关表示这台 Mac 要不要提供这个服务，打开沿用启动，关闭沿用停止。可用时，地址区放固定网关地址。主操作是复制只含 phonestation 的接入配置，使用与屏幕页相同的高对比按钮；复制地址和 Authorization 是文字按钮，令牌不展示明文。仅远程时开关保持开且不能拨动，说明请到手机「MCP 服务」中关闭。已暂停时开关不动，并给出「查看恢复方法」。「能力与授权」留在这一路的下方，进入文件、命令、屏幕和通知分组。

「MT 管理器」没有开关。标题右侧标明未保存、已保存、正在检查，或在听时的工具数量。已保存的地址按当前手机留在这台 Mac；还没有时，用这台手机当前 adb 记录里的局域网地址和默认端口 8787 填上，打开页面时检查这一条。检查成功才写入。连不上不清除已保存的地址；若此时知道另一个局域网地址，可以只换主机再检查。建议地址检查失败时，说明只留失败原因，「检查这个地址」降为普通按钮；草稿改过，或令牌被拒绝，才再成为主按钮。已保存但失败时，检查仍是主按钮。已保存并且在听时，复制 MT 配置；手机工位可用时另外提供两路配置。字段里有内容就可以检查，写错时在字段下给出原因。令牌只进钥匙串，界面不回显，平时不展开，留空表示保留已有令牌。在听时显示工具数量，失败时给出原因。清除已保存的地址或令牌前需要确认。这里不启动或停止 MT，也不把 MT 的工具并进手机工位的网关。组下说明同一局域网、APK 反编译和 ZIP 只在这一路，删除不进手机工位的回收站。

远程设置使用原生 `TextField` / `SecureField`、系统圆边框、显式标签和 checkbox。默认只保存 Mac，无需 adb；「同时配置手机」显示第二枚密码字段和 adb 条件说明。主操作沿用 `.borderedProminent`，绑定默认键盘动作；仅当前配置存在时显示清除入口，并通过应用确认弹窗处理。读取配置或执行任务期间字段与相关动作禁用，离开页面清空输入的秘密资料。错误固定在保存按钮前并使用更新提示辅助功能；通用反馈组件可带 small `ProgressView`。

### Mac 手机通知与应用图标横幅

通知设置页复用返回页头、`toggleRow()`、`elevatedGroup()` 与反馈条。接收开关下方新增「显示应用图标横幅」，默认开启；开启时显示原生「预览横幅」按钮，预览正在执行、Mac 通知权限未授权或暂停接收时禁用。说明明确指出悬停保持、点击横幅打开本页、系统通知中心保留记录，以及自定义横幅独立于系统专注模式；关闭此项恢复系统横幅。

手机图标接口导出已选择应用的 96×96px PNG，Mac 用横幅图标尺寸显示；缺图或解码失败时使用次要色的 SF Symbol `app.fill`，不丢弃通知。应用名和关闭符号使用 `.secondary`，标题与正文沿用默认语义文字色。关闭符号为 10pt semibold，按钮有明确辅助功能标签；图标不重复进入辅助功能遍历。

源码规定横幅 6 秒后收起，悬停时保持，移开后重新计 6 秒。队列最多三条，最新在上；同一包名和通知 key 的更新替换原横幅。点击主体收起当前横幅并打开 Mac「手机通知」页，关闭按钮只收起当前条目；关闭自定义横幅或暂停接收会清空正在显示的横幅。屏幕休眠、会话失活或屏幕配置变化也会收起。自定义模式下系统通知中心只保留 passive 记录，系统预览设为永不显示时横幅使用「收到一条新通知」并隐藏正文。这些行为由源码定义，当前截图评审没有完成实机交互验证。

Mac 原生悬停底色使用 0.12 秒 ease-out。通知横幅首次进入时以原生 `NSAnimationContext` 在 0.18 秒内从右侧偏移 12pt 回到原位；系统减少动态效果开启时跳过进入动画。

### 手机功能开关（Android 67 / Mac 30）

手机首页连接概览内的「暂停／恢复使用」控制总开关，状态栏下拉的「手机工位」快捷开关是同一开关的系统入口（行为见 [功能语义](docs/features.md)）；「设置 → 功能管理」管理各项功能。功能页按通知与剪贴板、文件与命令、画面与控件分组，每项保留原生开关，只在缺少权限时显示状态原因和处理入口。Mac 从设置的「手机能力与授权」进入完整功能管理，从主窗口「AI 接入」的「能力与授权」进入对应能力分组。远程访问仍由手机独立授权，配色与原生组件沿用已有规则。旧版实机验证见 [功能开关历史](docs/history/features.md)。


### 设置反馈与返回

首页通知摘要同时考虑手机通知同步和电脑提醒：独立启用时分别显示「同步已就绪」或「提醒已开启」，两个方向可用时显示「均已就绪」；缺项优先提示，暂停覆盖运行状态。通知功能开关在后台保存，失败恢复显示实际选择；功能管理的保存反馈放在被操作项下方。暂停时可保存偏好，并明确恢复后生效。

`statusLinkRow()` 在大字号或小于 340dp 的窄屏上把状态放到名称下方，允许完整换行；普通字号的状态最多两行。`valueRow()` 同样支持上下排列，开关标签不再限制两行。浅色提示文字使用更深的 `android-waiting-light`，深色保留原有语义色。说明折叠控件保留展开状态、原生点击反馈和辅助功能描述。

主窗口和设置窗口各记一条进入路径。返回已有上级会收拢该窗口自己的路径，不累计循环，也不改另一扇窗口的页面。设置窗口标题为「当前页 · 手机工位」；功能分组打开时用分组名。主窗口标题保持「手机工位」。回到概览会清空主窗口路径，不自动打开控制中心，也不跳进配对。尚未配对时，需要配对的入口打开设置里的连接。红色关闭按钮与 ⌘W 只关闭当前窗口，不弹出控制中心。Esc 先取消应用弹窗；在命令编辑、工位配对、远程接入或远程访问范围上再按一次，沿该窗口的返回路径退一层。目的地上的根页面没有返回。
