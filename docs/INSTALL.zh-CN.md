# 安装 PulseBar

[English](INSTALL.md) | **简体中文** · [项目概览](../README.zh-CN.md)

## 环境与安装包

PulseBar 2.2.3（build 11）支持 Apple Silicon 与 macOS 13+，原生小组件需要 macOS 14+。可从 [GitHub Releases](https://github.com/xixiba-ai/PulseBar/releases) 下载 `PulseBar-2.2.3.zip` 和 `SHA256SUMS.txt`。

在项目目录用提供 WidgetKit 的 macOS SDK 运行 `./build.sh` 来构建包含小组件的应用，或用 `PULSEBAR_WIDGETS=0 ./build.sh` 仅构建主应用。输出为 `build-v2/PulseBar.zip` 与 `build-v2/PulseBar.app`。其他构建选项见 [README](../README.zh-CN.md)。

## 安装或替换旧版

1. 通过旧版 PulseBar 的状态栏右键菜单或 **… → 退出**，先退出正在运行的应用。
2. 解压安装 ZIP，将 **PulseBar.app** 复制到 **/Applications（应用程序）**；存在旧版时替换。
3. 从 **/Applications/PulseBar.app** 启动。以后始终从这里打开，避免误启动下载或构建目录中的副本。
4. 在状态栏找到 PulseBar，点击打开监控面板；右键或 **…** 菜单可打开配置及独立窗口。

替换应用会保留现有本机配置与历史，不会自动启用登录启动或文件夹同步。ZIP 打包可避免携带同步构建文件夹中的额外文件属性；不要通过移动仍在同步的应用包完成安装。

## 首次打开的系统提示

默认安装包采用 ad hoc 签名，未经 Apple 公证。该签名用于完整性校验，不验证 Developer ID 身份；macOS 可能拦截首次启动。

确认安装包来源后，先尝试打开一次。若决定通过系统例外继续，可到**系统设置 → 隐私与安全性 → 仍要打开**，选择 PulseBar 并按 macOS 提示操作。受管理的 Mac 可能限制此选项。若系统提示恶意软件或应用已损坏，请停止安装，重新获取核验过的安装包，或从可信源码构建。

本机构建的安装包可检查签名：

```sh
codesign --verify --deep --strict /Applications/PulseBar.app
```

如需核验下载的安装包，在 ZIP 与校验和文件所在目录执行 `shasum -a 256 -c SHA256SUMS.txt`。

## 语言与小组件

在配置中选择**跟随系统 / 简体中文 / English**。默认选择系统首选语言中的首个支持语言，没有匹配时回退英文。切换立即生效，仅保存在本机，用户自定义内容保留原文。

使用小组件时，先打开安装后的主应用一次，再右键桌面选择**编辑小组件**，或打开通知中心小组件编辑器，搜索 PulseBar。小组件跟随系统语言，不共享主应用手动选择的语言。详情见[小组件说明](../Widgets/README.zh-CN.md)。图库实际显示仍待完整人工验收。

## 默认设置与本机数据

登录启动和文件夹同步默认关闭。历史保存在 `~/Library/Application Support/PulseBar/history.json`，偏好设置保存在本机。主动导出与可选文件夹同步仅向所选目录写入指定数据。替换安装会保留这些文件。
