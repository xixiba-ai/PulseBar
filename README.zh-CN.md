# PulseBar

[English](README.md) | **简体中文**

原生 macOS 状态栏监控工具，可定制状态栏组件、查看系统与硬件历史，并按进程查看 CPU、内存、网络及磁盘活动。当前版本为 **2.3.0（构建 13）**。版本变更见[更新记录](CHANGELOG.md)。

## 环境与安装

- Apple Silicon Mac，macOS 13 或更新版本。
- 构建主应用需要 Xcode Command Line Tools。
- 原生小组件需要 macOS 14+，构建需要提供 WidgetKit 的 macOS SDK。

可在 [GitHub Releases](https://github.com/xixiba-ai/PulseBar/releases) 下载 ZIP 和 SHA-256 校验和，也可从源码构建。安装步骤见[安装说明](docs/INSTALL.zh-CN.md)。安装包采用 ad hoc 签名，未经 Apple 公证。

```sh
./build.sh
```

输出为 `build-v2/PulseBar.app` 与 `build-v2/PulseBar.zip`。只有 Command Line Tools 时，可不构建小组件：

```sh
PULSEBAR_WIDGETS=0 ./build.sh
```

完整 Xcode 位于自定义路径时，使用 `PULSEBAR_XCODE_DIR=/path/to/Xcode.app ./build.sh`。`PULSEBAR_BUILD_DIR` 指定输出目录，`PULSEBAR_SIGNING_IDENTITY` 选择本机已有签名身份。脚本不修改系统全局 Xcode 选择。构建使用系统框架，不安装依赖、不添加管理员辅助程序。

## 语言

应用和文档支持简体中文与英文。应用默认按系统首选语言顺序选择首个支持的语言，没有匹配时回退英文。在**配置**中选择**跟随系统 / 简体中文 / English**，可立即切换。语言偏好仅保存在这台 Mac，不参与文件夹同步；自定义文字、标签、路径及其他用户内容保留原文。

小组件独立跟随系统语言。它们运行于独立进程，不共享主应用手动选择的语言。

## 功能

- 在「配置 → 采样与告警」调整后台与电池策略。默认关闭主面板后，系统采样间隔不变，进程扫描约每 15 秒一次（电池供电时约 20 秒），暂停进程 GPU、ps 和 nettop；异常时短暂恢复相关采集。重新展开会立即采样，速率需等待第二个样本。
- 「异常事件」记录持续高 CPU、内存压力、大流量和可用磁盘空间不足，可设置各项阈值与持续时间。系统通知默认关闭。事件最多保存 2,000 条，随分钟历史一起清除。进程排名是事件期间的观测结果。
- 在历史图表悬停查看分钟值，拖动框选放大，点击「恢复完整范围」返回。旧记录仅有分钟值，新记录另存采样峰值。
- 进程表可按应用分组或平铺。展开后可对单个进程操作。「性能诊断」展示采样耗时、后台任务和本次运行的最近错误。
- 菜单栏可切换按组件、紧凑、固定总宽布局，支持开发与移动办公预设。开发构建为 12，使用 `PULSEBAR_CHANNEL=stable ./build.sh` 构建正式渠道 13。

- 状态栏默认双行显示 CPU、内存及上传/下载。黑白模式自动适应菜单栏外观，关闭后使用自定义颜色。点击状态项展开面板，再次点击、点击外部或按 Escape 收起。
- 添加最多 16 个组件，选择文字、图标+数值、双行、折线+数值、柱形、圆环+数值；调整顺序、宽度、字号、标签、精度、单位、颜色和阈值。非数值指标仅提供适用样式。
- 使用合并或独立状态项；独立项可按住 ⌘ 拖动。菜单栏空间不足时，由 macOS 决定显示位置。
- 监控 CPU/各核心、RAM/内存压力/交换、存储卷、网络速度与流量、GPU、温度、风扇、电池健康、蓝牙与可读取的 AirPods 部件电量、运行时间及自定义文字。硬件数据取决于 Mac 和连接设备，缺失读数显示 `—`。
- 在「配置 → 概览卡片」中选择、排列汇总卡，或添加 GPU、温度、流量等独立指标卡。可选择网络接口、1/2/5/10 秒采样间隔及图表样式；进程网络启用时每 2 秒采样。
- 默认自动检查 GitHub Releases，每天最多检查一次。可在「配置 → 同步与更新 → 软件更新」关闭自动检查、手动检查，或确认安装并重启。
- 查看 1 小时/24 小时/7 天/30 天分钟历史，保留 1/7/30 天并导出 CSV。今日与会话流量可分别重置，仅统计应用运行期间。
- 右键或通过 **…** 菜单打开独立窗口、悬浮面板和配置。重新打开应用显示独立窗口。登录启动默认关闭，需手动开启。
- 配置自动本机保存，支持 JSON 导入导出，可选 iCloud Drive 或其他共享文件夹同步。同步默认关闭，采用最新有效配置并保留各设备版本；不含历史与进程数据。登录启动、网络接口及语言仍保持本机值。
- 六种原生小组件提供概览、CPU、内存、存储、网络和电池，支持小号和中号。刷新限制见[小组件说明](Widgets/README.zh-CN.md)。
- 按名称、PID 或可执行文件路径搜索进程；按 CPU、GPU、内存、上传/下载、磁盘读写排序，不可用值始终置后。双击进程查看详情。
- 经确认后，可对允许操作的用户进程发送 SIGTERM（结束）或 SIGKILL（强制结束）。强制结束可能丢失未保存的工作。root/系统进程、PID 0/1、PulseBar 自身、其他用户及无法核验身份的进程受保护；不请求管理员权限。

## 数据口径与限制

后台串行队列完成采集。状态栏图表保留最近 60 个有效样本并跳过不可用值。历史按分钟聚合：内存压力取最严重等级，其他数值取均值。

| 指标 | 来源与含义 |
| --- | --- |
| 系统 CPU | Mach CPU tick 差值，全部逻辑核心合计为 0–100%。 |
| 进程 CPU | `proc_pid_rusage` 的用户/系统 CPU 时间经 Mach timebase 转换后的区间差值。单核心满载为 100%，多线程可以超过 100%。 |
| 进程 GPU | IOAccelerator 客户端公开的累计 GPU 纳秒时间（`accumulatedGPUTime` 或 `AppUsage`）区间差值 ÷ 经过时间 × 100；是 GPU 时间比例，并行队列可超过 100%，不等于系统 GPU 占用率。按进程身份与客户端核验，首轮、客户端/计数变化或驱动不支持时显示 `—`。AppUsage 不公开稳定队列 ID；队列被替换但数量不变且新计数更大时，无法保证识别变化。 |
| 系统内存 | active + wired + 物理压缩页占用，是工作内存估计；可能与活动监视器不同，不代表内存压力。 |
| 进程内存 | 可读取时使用物理内存 footprint。 |
| 受保护进程 CPU/内存 | libproc 无权限时，使用 `/bin/ps` 的滚动平均 CPU 与 RSS，每 6 秒更新，最多保留 12 秒；详情标注不同口径。仍不可读取时显示 `—`。 |
| 系统网络 | 默认启用的 `en*` 接口的 `NET_RT_IFLIST2` 64 位计数差值。手动选择重叠的物理/VPN/桥接接口可能重复统计；接口变化重新建立基线。 |
| 进程网络 | 启用时系统 `nettop` 每 2 秒按 PID 采集 TCP/UDP 累计字节，按实际经过时间计算速度，约有一个采样周期延迟。 |
| 进程磁盘 | `proc_pid_rusage` 存储 I/O 字节的区间差值；缓存命中不计入，不等于每次 read/write 调用或全盘吞吐。 |
| 存储 | `/System/Volumes/Data` 总量及当前用户可用空间；APFS 共享容器与可清理空间可能使结果与 Finder 不同。 |
| 电池 | 内置电池信息；没有电池的 Mac 不提供该读数。 |

`—` 表示预热、未连接、进程退出、无权限、计数复位或数据过期，不是零。可读取的真实零显示为零。进程网络 8 秒没有新帧即标记过期，采样失败每 30 秒重试。部分受保护进程无法读取启动身份，网络归属仅按 PID 与名称连续性尽力匹配，不能保证 PID 重用后的精确归属。

温度为匹配传感器组均值，风扇为最高可读取转速。AirPods 仅显示 macOS 提供的部件电量。传感器与设备报告因机型而异，不编造缺失值。

结束进程前，PulseBar 核验 UID、启动时间与 Mach audit token，再向该具体进程实例发送信号。身份或权限检查失败会显示原因，不退回仅按 PID 强杀。退出时停止自己的 nettop 采样进程；生命周期辅助程序也会在主应用崩溃或被强制结束时清理它。

PulseBar 提供自己的监控功能，不宣称与 Usage Pro 完整功能对等。文件夹同步仅同步配置，并非 CloudKit 历史同步；不提供 iPhone/iPad 伴侣应用或其他设备远程历史。

## 隐私

无遥测。历史保存在 `~/Library/Application Support/PulseBar/history.json`，配置保存在本机偏好设置。主动导出或启用文件夹同步时，仅向所选目录写入指定数据；云端上传由用户选择的同步服务处理。

源码仓库排除个人配置、运行历史、构建缓存及应用包。安装包作为 GitHub Release 附件发布。

## 验证

```sh
build-v2/PulseBar.app/Contents/MacOS/PulseBar --self-test
build-v2/PulseBar.app/Contents/MacOS/PulseBar --sampling-self-test
build-v2/PulseBar.app/Contents/MacOS/PulseBar --process-self-test
build-v2/PulseBar.app/Contents/MacOS/PulseBar --anomaly-self-test
build-v2/PulseBar.app/Contents/MacOS/PulseBar --settings-self-test
build-v2/PulseBar.app/Contents/MacOS/PulseBar --localization-self-test
build-v2/PulseBar.app/Contents/MacOS/PulseBar --popover-self-test
build-v2/PulseBar.app/Contents/MacOS/PulseBar --window-self-test
build-v2/PulseBar.app/Contents/MacOS/PulseBar --dialog-self-test
build-v2/PulseBar.app/Contents/MacOS/PulseBar --diagnose
./test-folder-sync.sh
python3 Tests/NettopLifetime.py build-v2/PulseBar.app/Contents/MacOS/PulseBar
python3 Tests/NettopTimeout.py
codesign --verify --deep --strict build-v2/PulseBar.app
```

应用自检覆盖解析、计数、身份变化与保护策略，信号测试只操作自己创建的一次性子进程。配置测试使用真实模型与 SwiftUI 绑定，偏好设置和临时目录隔离。弹窗测试使用原生 AppKit 对象与事件夹具。诊断仅采样，不管理进程；生命周期测试只操作自己的测试进程。

2.2.2 已通过 38 项原生弹窗、114 项配置、25 项双语、50 项应用检查，以及主应用／小组件版本和安装包严格签名验证。真实事件日志确认了失活先于转发点击的根因，候选版现场记录到了多次状态栏点击后面板正常收起。

2.2.1 已通过 33 项原生弹窗、114 项配置、25 项双语、50 项应用检查，以及安装包版本和签名验证。旧坐标回归在修复前失败、修复后通过；实际鼠标点击的偶发场景尚未独立复现。

2.2.0 已通过 27 项原生弹窗、114 项配置、25 项双语、50 项应用检查（含 GPU 计数回归），以及主应用／小组件版本和安装包严格签名验证。

2.1.1 已通过 30 项原生弹窗检查，覆盖真实 SwiftUI 配置界面、菜单动作、动画完成及状态项重建。打包后的应用同时通过 106 项配置、25 项双语、36 项应用检查，以及主应用／小组件版本与严格签名验证。菜单跟踪使用注入的事件夹具，实际鼠标端到端操作尚未验证。

2.1.0 已通过 25 项双语、106 项配置、36 项应用、14 项弹窗、9 项文件夹同步检查，以及主应用／小组件构建和 ZIP 签名验证。

双语测试覆盖翻译占位符、运行时切换、本机偏好持久化、旧配置兼容与用户文字保留；已检查使用隔离数据渲染的中英文配置页和概览页。

此前构建已通过应用、配置、弹窗、文件夹同步、采样生命周期和签名检查，也通过小组件构建与沙箱读数探针。这些检查不能代替真实用户交互：**配置页面的完整点击流程及 WidgetKit 图库中的实际显示尚未完成人工验收**。最低系统版本也未在全部支持的 Mac 和系统版本上逐一验证。

界面检查可加 `--show` 展开面板，或加 `--window` 打开独立窗口。普通首次启动仅显示状态栏。

## 代码位置

- `Sources/Bridge.c`、`HardwareBridge.c`：原生系统接口与进程身份核验。
- `Sources/Monitor.swift`、`Hardware.swift`：系统/进程采样与硬件读数。
- `Sources/Configuration.swift`、`StatusRendering.swift`：组件配置与绘制。
- `Sources/DashboardV2.swift`、`SettingsInterface.swift`、`Interface.swift`：概览、配置与进程表格。
- `Sources/History.swift`、`FolderSync.swift`：本机历史与可选配置同步。
- `Sources/main.swift`：生命周期、自检与诊断入口。
- `Widgets/`：独立 WidgetKit 扩展与读数探针。
- `Resources/`：应用图标源文件与生成提示词；`build-icons.sh` 生成嵌入的 ICNS。
