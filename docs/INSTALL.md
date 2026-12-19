# Install PulseBar

**English** | [简体中文](INSTALL.zh-CN.md) · [Project overview](../README.md)

## Requirements and package

The source tree builds PulseBar 2.3.0 development (build 12) by default for Apple Silicon and macOS 13+. Native widgets require macOS 14+. Stable ZIPs and their `SHA256SUMS.txt` files are on [GitHub Releases](https://github.com/xixiba-ai/PulseBar/releases).

From the project directory, run `./build.sh` with a macOS SDK that includes WidgetKit, or run `PULSEBAR_WIDGETS=0 ./build.sh` to build the main app only. The result is `build-v2/PulseBar.zip` and `build-v2/PulseBar.app`. See the [README](../README.md) for build options.

## Install or replace an older version

1. Quit any running older PulseBar using its menu bar context menu or **… → Quit**.
2. Extract the installation ZIP and copy **PulseBar.app** into **/Applications**, replacing the older application if present.
3. Launch **/Applications/PulseBar.app**. Always launch this installed copy rather than a copy in Downloads or the build directory.
4. Look for PulseBar in the menu bar. Click it to open the monitor panel; use the context menu or **…** menu for Settings and a separate window.

Replacing the application preserves existing local settings and history. It does not enable login launch or folder sync. ZIP packaging avoids carrying extra filesystem attributes from synchronized build folders; do not install by moving an application that is still being synchronized.

## First-launch system prompts

The default package is ad hoc signed and has not been notarized by Apple. Its signature checks integrity without verifying a Developer ID. macOS may block first launch.

After verifying the package's source, try opening the app once. If you choose to proceed with a system exception, use **System Settings → Privacy & Security → Open Anyway** for PulseBar and follow macOS prompts. Managed Macs may restrict this option. If macOS reports malware or a damaged app, stop and obtain a verified package or rebuild from trusted source.

For a locally built package, check the app's signature:

```sh
codesign --verify --deep --strict /Applications/PulseBar.app
```

For a downloaded package, run `shasum -a 256 -c SHA256SUMS.txt` from the directory containing the ZIP and the release checksum file.

## Language and widgets

In Settings, choose **Follow System / 简体中文 / English**. The default is the first supported system language, falling back to English. Changes take effect immediately and stay local to this Mac; user-defined content is preserved.

For widgets, launch the installed app once, then right-click the desktop and choose **Edit Widgets**, or open the notification-center widget editor, and search for PulseBar. Widgets follow the system language rather than the app's manual language choice. See the [widget guide](../Widgets/README.md). Actual gallery display still requires full manual acceptance testing.

## Defaults and local data

Login launch and folder sync are off by default. History is stored in `~/Library/Application Support/PulseBar/history.json`; preferences remain local. Optional exports and folder sync write only selected data to your chosen directory. A replacement installation retains these files.
