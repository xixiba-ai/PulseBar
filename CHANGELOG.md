# Changelog / 更新记录

## 2.3.0 (build 13) — 2026-12-19

- Reduce background process scans and pause per-process network collection when the dashboard closes. Scale back hardware polling on battery.
- Group processes by app, inspect sampler diagnostics, and review sustained CPU, memory pressure, network and disk-space events with optional notifications.
- Inspect chart peaks, hover over individual minutes and drag to zoom. Switch menu bar layouts without losing custom widths. Show release notes and restore the previous app if startup fails.
- 关闭主面板后降低进程采样频率，暂停常驻进程网络采集。电池供电时降低硬件采集频率。
- 新增应用分组、性能诊断、CPU／内存压力／网络／磁盘空间事件追溯，以及可选的本机通知。
- 历史图表支持查看峰值、悬停和框选。菜单栏支持切换布局，保留自定义宽度。更新支持查看日志与启动失败回滚。

- Check GitHub Releases automatically or on demand, then verify and install updates from PulseBar after confirmation.
- Add individually selectable overview cards for GPU, temperatures, memory pressure, storage, traffic, and other metrics.
- 新增 GitHub Releases 自动和手动更新检查，确认后可在应用内校验并安装。
- 新增可单独选择的概览指标卡片，包括 GPU、温度、内存压力、存储及流量等。

## 2.2.3 (build 11) — 2026-12-04

- Add system, light, and dark appearance options and a localized About dialog with the app version and local data details.
- Keep file pickers and confirmation dialogs attached to their window, and keep the menu bar panel open while a dialog is active.
- Reduce memory retained by closed monitoring views, process-counter baselines, and history saves.
- 新增跟随系统、浅色与深色外观，以及显示版本和本机数据说明的双语「关于」窗口。
- 文件选择和确认对话框跟随所属窗口，使用对话框时保持状态栏面板打开。
- 降低监控视图关闭后、进程计数基线和历史保存占用的内存。

## 2.2.2 (build 10) — 2026-10-16

- Fix a confirmed menu-bar event sequence: app deactivation preceded the forwarded status-button click, closing the panel before that click reopened it.
- Keep the panel state through menu-host deactivation; dismiss when another regular application activates, or on outside click or Escape.
- 修复真实点击日志确认的问题：菜单栏宿主先触发失活，随后转发点击，旧逻辑提前关闭面板后又将其打开。
- 菜单栏宿主导致的失活保留面板状态；切换到其他普通应用、外部点击或 Escape 时收起。

## 2.2.1 (build 9) — 2026-10-16

- Identify status-button clicks by their destination window before testing current geometry, preventing a queued click from closing and reopening the popover after a layout change.
- Use recorded mouse-event positions for outside-click dismissal; extend regressions through application event dispatch and stale-coordinate fixtures.
- 优先按事件所属窗口识别状态栏点击，修复布局变化后排队点击被误判，导致弹窗关闭后又打开的问题。
- 外部点击使用事件记录的位置，新增应用事件分发与旧坐标回归检查。

## 2.2.0 (build 8) — 2026-10-16

- 配置组件支持点击整行空白与边缘选中；选择仅刷新组件编辑区，避免重绘实时状态预览，保留复选框与排序按钮独立操作。
- Make component rows selectable across their whitespace and padding; isolate editor selection updates from the live status preview while keeping checkbox and reorder actions independent.

- 状态栏左键按下即切换弹窗，取消显示动画；显式管理外部点击、Escape 和失活关闭，避免瞬态自动关闭与按钮动作竞争。状态项重建后等待有效窗口几何再重锚。
- Toggle the panel immediately on status-button mouse-down without animation; explicitly handle outside clicks, Escape and deactivation, and wait for valid status-window layout when reanchoring after configuration changes.
- 进程列表和双击详情新增 GPU 时间比例与排序；按 IOAccelerator 客户端累计 GPU 时间差分，不可用显示 `—`，并行队列可能超过 100%。
- Added sortable per-process GPU time ratios to the process table and details, using IOAccelerator client time deltas with unavailable values shown as `—`.

## 2.1.1 (build 7) — 2026-10-14

- Keep status-button dismissal consistent after opening configuration, including close events associated with menu tracking or activation.
- Cancel queued popover reopening when the user closes it while status components are being rebuilt.
- Extend native regressions with the real SwiftUI configuration view, menu actions, and status-item rebuilds.

- 修复配置入口后的状态栏收起逻辑，覆盖菜单跟踪及激活相关的提前关闭事件。
- 状态组件重建时，用户的收起操作会取消排队中的弹窗重开。
- 新增真实 SwiftUI 配置界面、菜单动作及状态项重建的原生回归测试。

## 2.1.0 (build 6) — 2026-10-14

- Add English and Simplified Chinese interfaces with immediate language switching in Settings. Follow the first supported system language by default, with English fallback.
- Keep the language preference local and excluded from folder sync; preserve user-defined text and labels.
- Localize widgets independently using the system language, and provide bilingual project, installation, and widget documentation.

- 新增中英文界面，配置中可立即切换；默认选择系统首选语言中的首个支持语言，没有匹配时回退英文。
- 语言偏好仅保存在本机，不参与文件夹同步；用户自定义文字与标签保持原文。
- 小组件独立跟随系统语言，项目、安装及小组件文档提供中英文版本。

## 2.0.3 (build 5) — 2026-10-14

- Replace the app icon with a cyan-to-purple pulse on a light rounded background; retain the existing menu bar monochrome setting.
- 应用图标改为浅色圆角底板上的青蓝至紫色渐变脉冲；状态栏仍遵循现有黑白配置。

## 2.0.2 (build 4) — 2026-10-14

- Fix recursive settings updates by validating a local copy before publishing and saving; add settings regressions for nested edits, persistence, and callbacks.
- Add an app icon and native ICNS generation during builds.
- Add a sampler lifecycle helper to clean up nettop after abnormal main-app termination.
- 修复配置递归更新崩溃，新增嵌套编辑、持久化与回调回归；构建时生成原生 ICNS 图标；主应用异常退出时清理自己的 nettop 采样进程。

## 2.0.1 (build 3) — 2026-10-14

- Fix reopening when clicking an already-open status item; preserve outside-click and Escape dismissal for combined and separate items.
- Close the panel before opening its context menu; add native popover regression tests.
- 修复再次点击状态项时面板重新打开的问题，保留外部点击与 Escape 收起；右键先收起面板，新增原生弹窗回归测试。

## 2.0.0 (build 2) — 2026-10-13

- Introduce customizable status components, system/hardware history, optional settings folder sync, and six native widgets.
- 新增可定制状态栏组件、系统与硬件历史、可选配置文件夹同步及六种原生小组件。
