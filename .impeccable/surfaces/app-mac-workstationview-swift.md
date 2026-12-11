---
version: 1
slug: "app-mac-workstationview-swift"
primary_target: "app/mac/WorkstationView.swift"
related_targets: ["app/mac/SettingsView.swift"]
---

Scope: Mac 主窗口与设置窗口。Visitor mode: operate。

人在 Mac 前整理这一台手机。要在几秒内知道连没连上、现在该进哪一项，并直接做投屏、截图、录屏或传文件。

## Direction contract

THESIS: 用左侧任务导航和右侧设备工作区，让人能认出当前的手机并开始操作。
OWN-WORLD: 暖石色侧栏配石墨色设备区。在线状态使用短文字和通道图形，赭色用于待处理。侧栏用字重与浅底标记当前项。
STORY: 先确认设备和连接，再投屏、截图、录屏或进入文件传送。进行中的操作可以停止，待处理事项直接进入对应页面。活动记录可按原编号查询结果。
FIRST VIEWPORT: 系统窗口按钮和应用名位于左侧，十个任务在可滚动列表中，设置固定在底部。概览右侧以设备名为标题。常用操作随字号重排，只有确实存在的任务和待办才占用一行。
FORM: 原生 SF Symbols、系统文字、14pt 圆角的设备与操作组，正文留在平整的工作区。设置为独立侧栏窗口。
FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance.

签名交互：悬停是一层很淡的墨，按下略微变淡；拖空白石面可以移动窗口。减少动态效果时不另加位移动画。
