# PulseBar native widgets

**English** | [简体中文](README.zh-CN.md) · [PulseBar](../README.md)

The WidgetKit extension offers overview, CPU, memory, storage, network, and battery widgets in small and medium sizes for the macOS 14+ desktop and notification center. Widgets read system APIs independently, without reading user files, requiring an App Group, or keeping the main app running.

Widgets support English and Simplified Chinese, using the first supported system language and falling back to English. The independent extension does not share the main app's manual language preference.

## Build and install

Use `./build.sh` from the project root with a macOS SDK that includes WidgetKit to embed and sign the extension automatically. `PULSEBAR_XCODE_DIR` accepts an Xcode.app path or its `Contents/Developer` directory. Otherwise the build uses `DEVELOPER_DIR` or `xcode-select -p`. When that points to Command Line Tools, the script also checks `/Applications/Xcode.app`.

The app and extension must use the same signing method. The default is ad hoc signing without Apple notarization; `PULSEBAR_SIGNING_IDENTITY` can select an existing identity. To build the extension separately:

```sh
./build-widgets.sh
```

This creates `build/Widgets/PulseBarWidgets.appex`. A standalone extension still needs embedding under the app's `Contents/PlugIns` and signing the containing app with the same identity. Prefer the integrated build for installation.

Quit an older app, install the new app in `/Applications`, and launch it from there. Then use **Edit Widgets** on the desktop or in notification center and search for PulseBar. See the [installation guide](../docs/INSTALL.md). Inspect registration with:

```sh
pluginkit -m -v -i local.pulsebar.monitor.widgets
```

A successful build, signature check, or registration does not verify actual widget display. **The complete WidgetKit gallery display has not yet received full manual acceptance testing.**

## Metrics and refresh

| Metric | Measurement |
| --- | --- |
| CPU | Two `HOST_CPU_LOAD_INFO` readings 0.3 seconds apart; total busy percentage across cores. |
| Memory | `hw.memsize` and `HOST_VM_INFO64`; active + wired + physical compressed pages, matching the app's estimate rather than every Activity Monitor category. |
| Storage | `statfs` on `/System/Volumes/Data`; ordinary-user available capacity, subject to APFS shared-container behavior. |
| Battery | Public `IOPowerSources` data for a built-in battery. Desktop Macs show no battery; failed reads show unavailable. |
| Network | Differences of `NET_RT_IFLIST2` 64-bit counters over the same 0.3-second interval for enabled `en*` interfaces. Avoids adding VPN/bridge/awdl traffic; resets or failed reads show unavailable. |

Each snapshot shows its sampling time. The timeline requests the next update after 15 minutes, but **macOS controls the actual schedule**. Widgets do not run continuously and do not provide the menu bar's second-level refresh. Network values are a short sample at snapshot time, not a continuous average between widget updates.

## Verification

```sh
PULSEBAR_WIDGET_BUILD_DIR=/tmp/pulsebar-widget-validation \
PULSEBAR_WIDGET_PROBE=build ./build-widgets.sh
/tmp/pulsebar-widget-validation/MetricsProbe.app/Contents/MacOS/MetricsProbe
```

`PULSEBAR_WIDGET_PROBE=build` builds only the probe; `=1` also runs it. The probe uses the extension's App Sandbox entitlement and checks CPU range, valid memory/storage bounds, and nonnegative network rates. Run it in a normal local session with permission to launch sandboxed apps.

Previous verification passed extension builds, Info.plist validation, ad hoc signature checks, registration, and the sandboxed metrics probe. The probe validates API access and data bounds, not WidgetKit gallery rendering. Network counters do not require network client/server entitlements because they do not open connections; acquired host port send rights are released.
