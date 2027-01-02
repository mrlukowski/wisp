<p align="center">
  <img src="docs/wisp-hero.png" width="800" alt="Wisp for macOS. A wave in the menu bar changes to a red exclamation mark when a background process needs attention. Both menus show example readings.">
</p>

<p align="center">
  <strong>A lightweight macOS menu bar monitor for runaway processes.</strong><br>
  <a href="#install">Install</a> · <a href="#using-wisp">Usage</a> · <a href="#alert-sensitivity">Sensitivity</a> · <a href="#alert-rules">Alert rules</a> · <a href="#lightweight-by-design">Resource use</a> · <a href="LICENSE">MIT license</a>
</p>

Wisp watches for sustained memory growth, critical memory pressure, heavy CPU usage, fast swap growth and sustained disk writes. During an alert, the wave turns into a **red exclamation mark**. A short beep can draw your attention to a new incident or escalation. Click the icon to see what happened or choose **Copy report** to capture the evidence.

Built with **Swift and AppKit**, Wisp samples about once a minute when your Mac is quiet. It loads the settings window only when you open it. There are no third-party packages, background services to install or accounts to create. The preview uses example data.

## Why Wisp exists

Imagine working normally while Spotlight's `mds_stores` grows from a few hundred megabytes to several gigabytes and eventually exceeds 100 GB of reported memory. By the time the Mac slows down, it can be hard to reconstruct what happened.

Wisp alerts you earlier. If an indexing service reaches 5 GB, Wisp marks it **Critical** at the next sample. At 8 GB it escalates to **Emergency**. You can save your work, check the process ID in Activity Monitor and copy a time series for diagnosis.

Other situations where Wisp helps include a growing editor helper, a build that keeps using multiple CPU cores after a job should have finished, or heavy writes during a large sync. A threshold crossing is a reason to investigate. Legitimate work can also cross these thresholds.

## Install

Requires **macOS 14 or later**. Build with a recent Xcode or the Command Line Tools for Xcode. The build targets the architecture of the current Mac. There are no package dependencies.

### From source

1. If `xcode-select -p` cannot find developer tools, run `xcode-select --install` and finish the installer.
2. Clone the repository. If you have already downloaded the source, open Terminal in its folder and skip the first two lines.
3. Build, test and open Wisp.

```sh
git clone https://github.com/mrlukowski/wisp.git
cd wisp
make test
make install
open "$HOME/Applications/Wisp.app"
```

Look for the wave near the clock. Wisp has no Dock icon or main window. To try it from the build directory without installing, run `make run`. Keep just one copy running.

### From a ZIP

On Apple Silicon, download the arm64 archive from [Releases](https://github.com/mrlukowski/wisp/releases/latest). Double-click the ZIP, move **Wisp.app** to **Applications** in your home folder and open it. Builds use an ad hoc signature and have no Apple notarization. If macOS blocks a downloaded build, build from the source you reviewed.

### Updating Wisp

Starting with 1.1.1, choose **Check for Updates…** in the Wisp menu. If a newer signed build is available for your architecture, choose **Download and Update** and then **Restart Wisp to Finish Update**. The app must be named `Wisp.app` and writable in its current location. Save any diagnostic report you need before restarting. Settings persist, while the in-memory history starts fresh.

Wisp checks the latest stable release on GitHub only when asked. Downloading requires a separate click. Wisp verifies the ZIP's detached Ed25519 signature with its built-in public key before unpacking it. It then checks the app's identity, version, architecture, minimum macOS version and code signature before replacing the running copy. A missing signature or incompatible build prevents the update. There is no scheduled check or privileged installer.

For 1.1.0 or a manual upgrade, quit Wisp and move the old copy aside before installing the new one. To upgrade from source, run `git pull --ff-only`, `make test` and `make install`, then launch Wisp. The Makefile installer refuses to overwrite an existing app.

## Using Wisp

- **Check the menu** for total CPU usage, swap in use and aggregate disk writes. CPU and write rates need two samples. A dash means a reading is unavailable.
- **Test the alarm** with **Settings → Test alert**. The red icon lasts four seconds. The 0.38-second tone plays if **Alert sound** is checked. Testing creates no load spike or history entry.
- **During an alert**, check the process name, measurement and PID when available. Choose **Activity Monitor** and use **View → All Processes** to include system services. Check Memory Pressure and Swap Used alongside the individual process. A rising trend after work stops warrants a closer look.
- **Recent alerts** holds the last 30 events for this session, including separate entries for memory escalations. Choose **Clear history** to remove them. Active conditions continue to appear.
- **Settings** lets you toggle the sound, CPU alerts and disk alerts. **Notification banners** and **Start at login** are opt-in. macOS may ask you to allow notifications or approve the login item. Memory and swap monitoring remain enabled while Wisp runs.
- An **orange exclamation mark** means the process sample failed. Wisp retries automatically. An active critical pressure alert keeps the icon red until macOS reports normal pressure.

Wisp never kills a process, purges RAM, rebuilds an index or changes system resource limits.

### Copy a diagnostic report

Click **Copy report** to put a plain-text English report on the clipboard, ready to paste into a support chat or an LLM. A checkmark briefly replaces the wave on a healthy Mac. The red icon takes priority during an alert.

The report includes the macOS version, RAM capacity, logical CPU count, current readings, up to 15 minutes of aggregate samples, active and recent alerts, and a short analysis request. Times are UTC. The largest process in each row can be different. Names and PIDs appear only for process alerts.

Monitoring and reports work offline. Wisp has no analytics. Only user-requested updates contact GitHub and its download service. Those requests expose standard connection data such as your IP address and the requested asset, which identifies the target architecture. Wisp sends no report, process data or preferences.

The report excludes command arguments, usernames, computer names, serial numbers and file paths. Clipboard managers, Universal Clipboard and notification history may retain data independently. **Review process names and times before sharing.** Copying replaces your current clipboard.

## Alert sensitivity

Choose **Settings → Sensitivity** to switch profiles immediately. **Balanced** keeps the original Wisp thresholds. Pick **Relaxed** for busy builds and virtual machines, or **Sensitive** to investigate an intermittent slowdown.

| Per-process or system limit | Relaxed | Balanced | Sensitive |
| --- | ---: | ---: | ---: |
| Memory per process | 35% | 25% | 15% |
| Memory growth | 4 GB | 2 GB | 1 GB |
| CPU per process | 300% | 200% | 100% |
| Writes across drives | 100 MB/s | 50 MB/s | 25 MB/s |
| Delay for process memory | 180 s | 90 s | 40 s |
| Delay for growth and indexing memory | 120 s | 60 s | 40 s |
| Delay for CPU | 300 s | 300 s | 120 s |
| Delay for writes | 240 s | 120 s | 60 s |
| Repeat cooldown | 20 min | 10 min | 5 min |

Open **Settings → Advanced settings…** for six sliders. The panel shows the memory limit in GB for your Mac and the separate limits for indexing services.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/settings-dark.png">
    <img src="docs/settings.png" width="428" alt="Wisp advanced settings with Balanced selected and six threshold controls">
  </picture>
</p>

- Set **Memory usage** from 10–50%, **Memory growth** from 0.5–8 GB, **CPU usage** from 50–500% and **Disk writes** from 10–500 MB/s.
- For **Alert delay**, pick the signal in the dropdown, then adjust its slider from 20–300 seconds. Each of the five signals keeps its own delay. The alert appears at the first qualifying sample.
- **Alert cooldown** controls how soon the same kind of incident can notify you again after recovery, from 1–60 minutes.
- Choose **Apply** to save changes locally. A manual adjustment shows **Custom**. Selecting a preset replaces the current values. **Cancel** discards your draft. **Reset to defaults → Apply** restores Balanced and leaves sound, login and notification preferences alone.

The copied report includes the current profile, effective thresholds and severity of process memory alerts. Delays apply to warnings, CPU usage and disk writes. Critical and Emergency memory levels, critical pressure and rapid swap growth have no configurable delay.

## Alert rules

These are the **Balanced** defaults. The menu displays MiB and GiB as MB and GB.

| Signal | Trigger |
| --- | --- |
| Growing process | Warning after two or more consecutive increases at 128 MiB/min or faster. The process must gain at least 2 GiB over 60 seconds or more and reach 3 GiB |
| Indexing service memory | Warning at 3 GiB for 60 seconds. Critical at 5 GiB and Emergency at 8 GiB on a single reading |
| Other process memory | Warning at 25% of RAM for 90 seconds. Critical at 50% and Emergency at 75% on a single reading. Warning and Critical have a 2 GiB minimum. Emergency is always above Critical |
| Memory pressure | Immediate alert when macOS reports critical pressure, even if a process sample is in progress or fails |
| Swap growth | An increase of at least 2 GiB in 120 seconds or less |
| CPU per process | At least 200% for five minutes, or 90% for an indexing service. One fully occupied core equals 100% |
| Disk writes | At least 50 MB/s across drives for two minutes |

Indexing services include `mds_stores`, `mds`, `mdworker`, `mdworker_shared`, `corespotlightd` and `mdwrite`. Their memory warning threshold uses the selected percentage of a 12 GiB reference value, capped at 5 GiB. Their CPU threshold is 45% of the selected CPU limit. Critical and Emergency thresholds stay fixed across profiles.

**Memory growth** applies to every process. Wisp uses the actual time between readings. At 128 MiB/min, a qualifying increase is 128 MiB in 60 seconds or about 42.7 MiB in 20 seconds. A single large allocation followed by stable usage cannot trigger this rule.

**Swap growth** uses the lowest reading within the last 120 seconds. If the window starts between two readings, Wisp also considers a linear estimate at that boundary. The alert says **Estimated** when the estimate supplies the lower baseline. A sudden jump can trigger an alert well before two minutes have passed.

### Escalation and recovery

Wisp shows one memory alert per process. During a continuous incident, it records each new highest severity once. A jump straight to Emergency produces one event. Crossing the same threshold repeatedly adds no further events.

Memory, CPU and write alerts use an 80% recovery level. The growth condition clears when usage drops below 80% of its observed peak or returns to the starting level. Repeat notifications for the same signal and process name have a ten-minute cooldown by default, even if a service restarts. A higher severity during an active incident can bypass the previous level's cooldown.

If several alerts arrive together, Wisp sends at most one banner and plays at most one sound. Critical system pressure takes priority, followed by Emergency and Critical process memory alerts. Ordinary sounds are spaced at least two minutes apart, or one minute with the shortest cooldown. A higher-priority alert can sound sooner. Sound and banners respect their separate settings.

## Lightweight by design

In five spot checks during the first 90 seconds after launch on an Apple Silicon Mac, **Wisp 1.1.0 used 12–30 MB of memory** according to the `MEM` column in macOS `top`. These readings cover the app process alone. Resource use varies with the Mac, workload and time spent in the interface.

- Wisp uses a native AppKit menu. It samples roughly every 60 seconds at rest and every 20 seconds during follow-up. System pressure events can prompt an earlier sample. Timings depend on macOS scheduling.
- A short-lived `/usr/bin/top` reads footprint and cumulative CPU time for processes, including other accounts' services. Its transient work is separate from Wisp's own footprint. Wisp uses `sysctl`, Mach CPU counters and IOKit for system data. It installs no privileged helper.
- Wisp retains one process snapshot, bounded monitoring state, up to 46 summary points and 30 incidents in memory. It writes no diagnostic log. Only preferences persist through Wisp itself.
- Wake, gaps longer than 75 seconds and backward clock changes reset the comparison window. Short spikes can pass between samples. Command names can be truncated by macOS. Aggregate write counters cannot identify the writer or measure SSD wear.

## Wisp 1.1.1 – More reliable memory alerts

- Memory growth detection now accounts for the time between samples, including faster follow-up checks.
- Critical memory pressure reaches the menu immediately, independently of `top`.
- The rolling swap calculation estimates the window boundary when sample timing varies.
- Runaway processes can escalate from Warning to Critical and Emergency.
- The menu can check for updates and install a signed release on request.
- New deterministic regression tests cover timing, pressure events, escalation and 24 hours of simulated monitoring.

## Development

| Command | Purpose |
| --- | --- |
| `make build` | Compile, sign and verify `.build/Wisp.app` |
| `make test` | Run deterministic tests for parsing, profiles, detection, recovery, notification decisions and report privacy |
| `make check` | Read two live samples and verify the generated sound without playing it |
| `make preview` | Render menu headers and settings, exercise sliders, test a private pasteboard and simulate 24 hours of timeline samples |
| `make zip` | Create an architecture-specific archive under `.build/` |

The [detector](Sources/Detector.swift) evaluates alert rules and uses a [rolling window](Sources/SwapWindow.swift) for swap. The [monitor](Sources/Monitor.swift) handles pressure events and notification decisions. [Sampling](Sources/Sample.swift) and [system counters](Sources/SystemMetrics.swift) are separate from the [report formatter](Sources/Report.swift). Changes to alert rules should include a deterministic fixture in [Tests](Tests).

### Signing release archives

Maintainers use [SignUpdate.swift](Tools/SignUpdate.swift) with the existing release key in the macOS Keychain. Keep the key available for future releases. Generating a different key would prevent existing installations from authenticating updates. The private key stays out of the repository and app.

After `make zip`, compile the tool and compare its public key with the one in [Update.swift](Sources/Update.swift). Sign the exact archive that will be published. Upload the ZIP, its raw 64-byte `.sig` and its `.sha256` file to the matching `vX.Y.Z` release.

```sh
xcrun swiftc -O Tools/SignUpdate.swift -o .build/SignUpdate
.build/SignUpdate public-key
version=$(plutil -extract CFBundleShortVersionString raw Assets/Info.plist)
arch=$(uname -m)
name="Wisp-$version-$arch.zip"
cp ".build/Wisp-$arch.zip" ".build/$name"
.build/SignUpdate sign ".build/$name"
(cd .build && shasum -a 256 "$name" > "$name.sha256")
```

## Uninstall

Uncheck **Settings → Start at login** if enabled, choose **Quit Wisp**, and move `~/Applications/Wisp.app` to the Trash. To remove saved preferences as well, run `defaults delete com.mrlukowski.wisp` after quitting.

## License

[MIT](LICENSE) © 2026 mrlukowski.
