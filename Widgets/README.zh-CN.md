# PulseBar 原生小组件

[English](README.md) | **简体中文** · [PulseBar](../README.zh-CN.md)

WidgetKit 扩展提供概览、CPU、内存、存储、网络和电池六种小组件，支持小号与中号，用于 macOS 14+ 桌面和通知中心。小组件独立读取系统 API，不读取用户文件，不需要 App Group 或主应用持续运行。

小组件支持简体中文与英文，选择系统首选语言中的首个支持语言，没有匹配时回退英文。独立扩展不共享主应用手动选择的语言。

## 构建与安装

在项目根目录用提供 WidgetKit 的 macOS SDK 运行 `./build.sh`，会自动嵌入扩展并签名。`PULSEBAR_XCODE_DIR` 可填 Xcode.app 或其 `Contents/Developer` 路径。其余情况依次使用 `DEVELOPER_DIR`、`xcode-select -p`。选中 Command Line Tools 时也会检查 `/Applications/Xcode.app`。

主应用与扩展须使用相同签名方式。默认 ad hoc 签名，未经 Apple 公证；`PULSEBAR_SIGNING_IDENTITY` 可指定已有身份。单独构建扩展：

```sh
./build-widgets.sh
```

输出为 `build/Widgets/PulseBarWidgets.appex`。独立扩展仍需嵌入应用的 `Contents/PlugIns`，并以相同身份签名主应用；安装推荐使用完整构建。

先退出旧版，将新版安装至 `/Applications` 并从此启动，然后通过桌面或通知中心的**编辑小组件**搜索 PulseBar。参见[安装说明](../docs/INSTALL.zh-CN.md)。可查询注册状态：

```sh
pluginkit -m -v -i local.pulsebar.monitor.widgets
```

构建、签名校验或注册成功不等于实际显示验证。**WidgetKit 图库中的完整显示流程尚未完成人工验收。**

## 数据与刷新

| 指标 | 口径 |
| --- | --- |
| CPU | 两次 `HOST_CPU_LOAD_INFO` 读取，间隔 0.3 秒，计算所有核心总忙碌比例。 |
| 内存 | `hw.memsize` 与 `HOST_VM_INFO64`；active + wired + 物理压缩页，与主应用估计一致，不复刻活动监视器全部分类。 |
| 存储 | 对 `/System/Volumes/Data` 执行 `statfs`，显示普通用户可用空间，受 APFS 共享容器影响。 |
| 电池 | 公开 `IOPowerSources` 内置电池数据；台式 Mac 显示无电池，读取失败显示不可用。 |
| 网络 | 同一 0.3 秒间隔内，启用的 `en*` 接口的 `NET_RT_IFLIST2` 64 位计数差值；不叠加 VPN/bridge/awdl。计数重置或读取失败显示不可用。 |

每个快照显示采样时间，timeline 请求在 15 分钟后更新，但**实际刷新时间由 macOS 决定**。小组件不持续运行，不提供状态栏的秒级刷新。网络数值是快照时的短时采样，不代表两次更新间的持续平均速度。

## 验证

```sh
PULSEBAR_WIDGET_BUILD_DIR=/tmp/pulsebar-widget-validation \
PULSEBAR_WIDGET_PROBE=build ./build-widgets.sh
/tmp/pulsebar-widget-validation/MetricsProbe.app/Contents/MacOS/MetricsProbe
```

`PULSEBAR_WIDGET_PROBE=build` 仅构建探针；`=1` 还会运行。探针使用扩展相同的 App Sandbox entitlement，检查 CPU 范围、内存/存储有效且不超过总量、网络速度非负。请在允许启动沙箱应用的普通本机会话运行。

此前验证已通过扩展构建、Info.plist、ad hoc 签名、注册与沙箱读数探针。探针验证 API 权限及数值边界，不代替 WidgetKit 图库显示验收。网络计数不建立连接，因此无需 network client/server entitlement；获取的 host port send right 会显式释放。
