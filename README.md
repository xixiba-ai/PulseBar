# PulseBar

**English** | [简体中文](README.zh-CN.md)

A native macOS menu bar monitor with customizable status items, system and hardware history, and per-process CPU, memory, network, and disk activity. Current version is **2.3.0 (build 13)**. See the [changelog](CHANGELOG.md).

## Requirements and installation

- Apple Silicon Mac running macOS 13 or later.
- Xcode Command Line Tools to build the main app.
- macOS 14 or later for native widgets. Building them requires a macOS SDK with WidgetKit.

Download the ZIP and SHA-256 checksum from [GitHub Releases](https://github.com/xixiba-ai/PulseBar/releases), or build from source. See the [installation guide](docs/INSTALL.md). The package uses ad hoc signing and ships without Apple notarization.

```sh
./build.sh
```

The app and ZIP are written to `build-v2/`. To build without widgets:

```sh
PULSEBAR_WIDGETS=0 ./build.sh
```

For a custom Xcode location, use `PULSEBAR_XCODE_DIR=/path/to/Xcode.app ./build.sh`. `PULSEBAR_BUILD_DIR` changes the output directory; `PULSEBAR_SIGNING_IDENTITY` selects an existing local signing identity. The scripts do not change the global Xcode selection. Building uses system frameworks without installing dependencies or adding a privileged helper.

## Languages

The app and documentation support English and Simplified Chinese. By default, the app chooses the first supported language in your system language preferences, falling back to English. In **Settings**, choose **Follow System / 简体中文 / English** to switch immediately. This preference is saved only on this Mac and is excluded from folder sync. Custom text, labels, paths, and other user content keep their original text.

Widgets follow the system language independently. They run in a separate process and do not share the app's manual language selection.

## Features

- Settings → Sampling & Alerts controls smart sampling and battery saving. Closing the dashboard keeps system metrics live, slows process scans to about 15 seconds (20 on battery), and pauses process GPU, ps and nettop. Anomalies briefly resume relevant sampling. Opening the dashboard triggers a fresh scan. Rates need two readings.
- Events tracks sustained CPU, memory pressure, network and low disk space conditions with adjustable thresholds and durations. Notifications are opt-in. Up to 2,000 events are kept and cleared with history. Process rankings are observations during the event.
- Hover over history for minute values, drag to zoom and restore the full range with one click. New minutes include sampled peaks. Older records show minute values.
- Group processes by app or use the flat list. Expand to act on individual processes. Diagnostics shows sampling time, background jobs and recent errors.
- Choose custom, compact or fixed-width layouts and development or mobile presets. Local development builds use build 12. Use `PULSEBAR_CHANNEL=stable ./build.sh` for stable build 13.

- The default menu bar shows CPU, memory, and upload/download in two rows. Monochrome rendering adapts to the menu bar appearance; turn it off to use custom colors. Click a status item to open the panel, and click again, outside the panel, or press Escape to close it.
- Add up to 16 status components with text, icon and value, two-row, sparkline and value, bar, or ring and value styles. Adjust order, width, font, labels, precision, units, colors, and thresholds. Non-numeric metrics offer only applicable styles.
- Use one combined status item or separate items. Separate items support Command-drag positioning. macOS controls visibility when menu bar space is limited.
- Monitor CPU and cores, RAM and memory pressure, swap, storage volumes, network rates and totals, GPU, temperatures, fans, battery health, Bluetooth and available AirPods battery levels, uptime, and custom text. Hardware availability depends on the Mac and connected devices; missing readings appear as `—`.
- In Settings → Overview Cards, choose and reorder summary cards or add individual metrics such as GPU usage, temperatures, and traffic. Choose network interfaces, sampling intervals of 1/2/5/10 seconds, and chart styles. Active process network sampling runs every 2 seconds.
- PulseBar checks GitHub Releases automatically at most once a day. In Settings → Sync & Updates → Software Update, turn off automatic checks, check manually, or confirm installation and relaunch.
- View minute-level history over 1 hour, 24 hours, 7 days, or 30 days; retain 1/7/30 days and export CSV. Daily and session traffic totals can be reset separately and count only while the app runs.
- Open a separate window, floating panel, or Settings from the context menu or **…** menu. Reopening the app shows the separate window. Login launch is off by default and requires explicit activation.
- Save settings locally, import/export JSON, or optionally sync settings through a shared iCloud Drive or other folder. Sync is off by default, adopts the newest valid configuration, and keeps each device's revision. History and process data are excluded. Login launch, network interface selection, and language remain local.
- Six native widgets provide overview, CPU, memory, storage, network, and battery views in small and medium sizes. See the [widget guide](Widgets/README.md) for refresh limits.
- Search processes by name, PID, or executable path; sort CPU, GPU, memory, upload/download, and disk read/write columns. Unavailable values sort last. Double-click a process for details.
- End an eligible user process with SIGTERM, or force-end it with SIGKILL, after confirmation. Force-ending can lose unsaved work. System/root processes, PID 0/1, PulseBar itself, other users' processes, and unverifiable identities are protected; no administrator privileges are requested.

## Data and limitations

Sampling runs on a serial background queue. Menu bar charts keep 60 valid samples and skip unavailable values. History aggregates by minute: the worst memory pressure level and averages for other numeric readings.

| Metric | Source and interpretation |
| --- | --- |
| System CPU | Mach CPU tick differences; total utilization across all logical cores is 0–100%. |
| Process CPU | Interval user/system CPU time from `proc_pid_rusage`, converted using the Mach timebase. One fully used core is 100%; multithreaded processes can exceed 100%. |
| Process GPU | Interval change in driver-exposed IOAccelerator client GPU nanoseconds (`accumulatedGPUTime` or `AppUsage`), divided by elapsed time × 100. This GPU time ratio can exceed 100% with overlapping queues and differs from system GPU utilization. Process identities and clients are checked; warm-up, client/counter changes, or unsupported drivers show `—`. AppUsage exposes no stable queue IDs; replacement queues with unchanged count and larger counters cannot always be detected. |
| System memory | Physical active + wired + compressed pages. This is a working-memory estimate, may differ from Activity Monitor, and is separate from memory pressure. |
| Process memory | Physical memory footprint when available. |
| Protected process CPU/memory | If libproc access is denied, `/bin/ps` provides rolling-average CPU and RSS every 6 seconds, retained for at most 12 seconds. Details label this different measurement. If also unavailable, fields show `—`. |
| System network | Differences of 64-bit `NET_RT_IFLIST2` counters on enabled `en*` interfaces by default. Selecting overlapping physical/VPN/bridge interfaces can double-count traffic. Interface changes reset the baseline. |
| Process network | When active, the system `nettop` sampler reports TCP/UDP byte totals by PID every 2 seconds. Rates use actual elapsed time and have roughly one sampling-period delay. |
| Process disk | Interval storage I/O bytes from `proc_pid_rusage`; excludes cache hits and does not represent every read/write call or whole-disk throughput. |
| Storage | Total and user-available capacity of `/System/Volumes/Data`. APFS shared containers and purgeable space can differ from Finder's presentation. |
| Battery | Built-in battery information; unavailable on Macs without a battery. |

`—` means warming up, disconnected, exited, inaccessible, reset, or stale; it does not mean zero. A readable zero is displayed as zero. Process network rates expire after 8 seconds without a frame, and failed sampling retries every 30 seconds. Some protected processes lack a readable start identity, so their network attribution uses PID and name continuity and cannot guarantee exact attribution after PID reuse.

Temperature readings are means of matching sensor groups; fan readings use the highest available speed. AirPods components appear only when macOS exposes their battery data. Sensors and device reporting vary; missing values are never invented.

Before signaling a process, PulseBar verifies its UID, start time, and Mach audit token, then signals that specific instance. Identity or permission failures are reported rather than falling back to an unsafe PID-only kill. Quitting also stops the app's nettop sampler; a lifecycle helper cleans it up if the main app crashes or is force-ended.

PulseBar provides its own monitoring features and does not claim complete feature parity with Usage Pro. Folder sync is configuration sync, not CloudKit history sync; there is no iPhone/iPad companion or remote-device history.

## Privacy

No telemetry. History stays at `~/Library/Application Support/PulseBar/history.json`; settings stay in local preferences. Export and optional folder sync write only the selected data to the chosen directory. Any cloud upload is handled by the user's selected sync service.

The source repository excludes personal settings, runtime history, build caches, and application packages. Installation ZIPs are attached to GitHub Releases.

## Verification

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

The application self-test covers parsing, counters, identity changes, and protection rules. Its signal tests act only on disposable child processes it creates. Settings tests use the real model and SwiftUI bindings with isolated preferences and temporary folders. Popover tests use native AppKit objects and event fixtures. Diagnostics sample metrics without managing processes; lifecycle tests exercise cleanup of their own test processes.

Version 2.2.2 passed 38 native popover, 114 settings, 25 localization, and 50 application checks, plus main app/widget version and strict package signature verification. Live event traces confirmed the deactivation-before-forwarded-click cause; subsequent candidate traces recorded repeated status clicks closing the visible panel.

Version 2.2.1 passed 33 native popover, 114 settings, 25 localization, and 50 application checks, plus package version/signature verification. Stale-coordinate regression tests failed on the previous implementation and pass with the fix; the intermittent physical-click scenario has not been independently reproduced.

Version 2.2.0 passed 27 native popover, 114 settings, 25 localization, and 50 application checks, including GPU counter regressions, plus main app/widget version and strict package signature verification.

Version 2.1.1 passed 30 native popover checks, including the actual SwiftUI configuration view, menu actions, animation completion, and status-item rebuilds. The packaged app also passed 106 settings, 25 localization, and 36 application checks, plus app/widget version and strict signature verification. Menu tracking is represented by injected event fixtures; a real mouse-driven end-to-end check remains unverified.

Version 2.1.0 passed 25 localization, 106 settings, 36 application, 14 popover, and 9 folder-sync checks, plus the main app/widget build and ZIP signature verification.

Localization tests check the translation catalogs and runtime switching, local-only persistence, old configuration compatibility, and preservation of user text. Isolated English/Chinese Settings and Overview renders were also inspected.

Previous builds passed application, settings, popover, folder sync, sampler lifecycle, and signature checks. Widget builds and sandboxed metrics probes have also passed. These checks do not replace user interaction: **the complete Settings click-through and actual WidgetKit gallery display have not yet received full manual acceptance testing**. The declared minimum OS versions have not been tested across every supported Mac and system version.

For UI inspection, launch with `--show` to expand the panel or `--window` to open a separate window. Normal first launch shows the menu bar item.

## Source layout

- `Sources/Bridge.c`, `HardwareBridge.c`: native system APIs and process identity checks.
- `Sources/Monitor.swift`, `Hardware.swift`: system/process sampling and hardware readings.
- `Sources/Configuration.swift`, `StatusRendering.swift`: component configuration and rendering.
- `Sources/DashboardV2.swift`, `SettingsInterface.swift`, `Interface.swift`: dashboard, settings, and process table.
- `Sources/History.swift`, `FolderSync.swift`: local history and optional settings sync.
- `Sources/main.swift`: app lifecycle and diagnostic/test entry points.
- `Widgets/`: independent WidgetKit extension and metrics probe.
- `Resources/`: app icon source and generation prompt; `build-icons.sh` produces the embedded ICNS.
