<p align="center">
  <img src="docs/wisp-hero.png" width="800" alt="Wisp for macOS. A wave in the menu bar changes to a red exclamation mark when a background process needs attention. Both menus show example readings.">
</p>

<p align="center">
  <strong>A lightweight macOS menu bar monitor for runaway processes.</strong><br>
  <a href="#install">Install</a> · <a href="#using-wisp">Usage</a> · <a href="#alert-sensitivity">Sensitivity</a> · <a href="#alert-rules">Alert rules</a> · <a href="#lightweight-by-design">Resource use</a> · <a href="LICENSE">MIT license</a>
</p>

Wisp watches for sustained memory growth, heavy CPU usage, fast swap growth and sustained disk writes. When a rule fires, the wave turns into a **red exclamation mark** and you hear a soft, short beep. Click the icon to see what happened or choose **Copy report** to capture the evidence.

Built with **Swift and AppKit**, Wisp samples about once a minute when your Mac is quiet. It loads the settings window only when you open it. There are no third-party packages, background services to install or accounts to create. The preview uses example data.

## Why Wisp exists

Imagine working normally while Spotlight's `mds_stores` grows from a few hundred megabytes to several gigabytes and eventually exceeds 100 GB of reported memory. By the time the Mac slows down, it can be hard to reconstruct what happened.

Wisp alerts you earlier. An indexing service that reaches 5 GB triggers a warning at the next sample. You can save your work, check the process ID in Activity Monitor and copy a time series for diagnosis. A quiet process stays out of the way.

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

### From a local build

If you have a locally built ZIP for your Mac, double-click it, move **Wisp.app** to **Applications** in your home folder and open it. Local builds use an ad hoc signature and have no Apple notarization. If macOS blocks a downloaded build, build from the source you reviewed.

To update, quit Wisp, move the previous copy to the Trash, then run `git pull --ff-only`, `make test` and `make install`. Launch the new copy. The installer refuses to overwrite an existing app.

## Using Wisp

- **Check the menu** for total CPU usage, swap in use and aggregate disk writes. CPU and write rates need two samples. A dash means a reading is unavailable.
- **Test the alarm** with **Settings → Test alert**. The red icon lasts four seconds. The 0.38-second tone plays if **Alert sound** is checked. Testing creates no load spike or history entry.
- **During an alert**, check the process name, measurement and PID when available. Choose **Activity Monitor** and use **View → All Processes** to include system services. Check Memory Pressure and Swap Used alongside the individual process. A rising trend after work stops warrants a closer look.
- **Recent alerts** appears after the first incident. It holds up to 30 entries for this session. Choose **Clear history** to remove them. Active conditions continue to appear.
- **Settings** lets you toggle the sound, CPU alerts and disk alerts. **Notification banners** and **Start at login** are opt-in. macOS may ask you to allow notifications or approve the login item. Memory and swap monitoring remain enabled while Wisp runs.
- An **orange exclamation mark** means the process sample failed. Wisp retries automatically. A red icon clears after the triggering condition recovers.

Wisp never kills a process, purges RAM, rebuilds an index or changes system resource limits.

### Copy a diagnostic report

Click **Copy report** to put a plain-text English report on the clipboard, ready to paste into a support chat or an LLM. A checkmark briefly replaces the wave on a healthy Mac. The red icon takes priority during an alert.

The report includes the macOS version, RAM capacity, logical CPU count, current readings, up to 15 minutes of aggregate samples, active and recent alerts, and a short analysis request. Times are UTC. The largest process in each row can be different. Names and PIDs appear only for process alerts.

Wisp has no network client or analytics. It does not collect command arguments, a username, computer name, serial number or file paths for the report. Clipboard managers, Universal Clipboard and notification history may retain data independently. **Review process names and times before sharing.** Copying replaces your current clipboard. Wisp never submits the report for you.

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

The copied report includes the current profile and effective thresholds. Critical memory pressure, rapid swap growth, an indexing service at 5 GB or another process at 50% of RAM trigger at the next reading regardless of the delay.

## Alert rules

These are the **Balanced** defaults. Memory values use binary units, shown as MB and GB in the menu.

| Signal | Trigger |
| --- | --- |
| Growing process | At least two consecutive increases of 128 MB or more over at least 60 seconds, gaining at least 2 GB in total and reaching 3 GB |
| Indexing service memory | 3 GB for 60 seconds or 5 GB at a single reading |
| Other process memory | 25% of installed RAM, with a 2 GB minimum, for 90 seconds, or twice that threshold at a single reading |
| Memory pressure | macOS reports critical pressure |
| Swap growth | At least 2 GB above the lowest reading in the previous 120 seconds |
| CPU per process | At least 200% for five minutes, or 90% for an indexing service. One fully occupied core equals 100% |
| Disk writes | At least 50 MB/s across drives for two minutes |

Indexing services include `mds_stores`, `mds`, `mdworker`, `mdworker_shared`, `corespotlightd` and `mdwrite`. Their memory threshold uses the selected percentage of a 12 GB reference value, capped at 5 GB. Their CPU threshold is 45% of the selected CPU limit. The general growth rule applies to every process.

A continuous condition produces one alert. To avoid repeated signals near a threshold, memory, CPU and write alerts use an 80% recovery level. Rapid growth uses the observed peak. Repeat notifications for the same signal and process name have a ten-minute cooldown by default. Automatic sounds are spaced at least two minutes apart, or one minute if you select the shortest cooldown.

## Lightweight by design

In five spot checks during the first 90 seconds after launch on an Apple Silicon Mac, **Wisp 1.1.0 used 12–30 MB of memory** according to the `MEM` column in macOS `top`. These readings cover the app process alone. Resource use varies with the Mac, workload and time spent in the interface.

- Wisp uses a native AppKit menu. It samples roughly every 60 seconds at rest and every 20 seconds during follow-up. System pressure events can prompt an earlier sample. Timings depend on macOS scheduling.
- A short-lived `/usr/bin/top` reads footprint and cumulative CPU time for processes, including other accounts' services. Its transient work is separate from Wisp's own footprint. Wisp uses `sysctl`, Mach CPU counters and IOKit for system data. It installs no privileged helper.
- Wisp retains one process snapshot, bounded monitoring state, up to 46 summary points and 30 incidents in memory. It writes no diagnostic log. Only preferences persist through Wisp itself.
- Sleep and long gaps reset the comparison window. Short spikes can pass between samples. Command names can be truncated by macOS. Aggregate write counters cannot identify the writer or measure SSD wear.

## Development

| Command | Purpose |
| --- | --- |
| `make build` | Compile, sign and verify `.build/Wisp.app` |
| `make test` | Run deterministic tests for parsing, thresholds, recovery, timing and report privacy |
| `make check` | Read two live samples and verify the generated sound without playing it |
| `make preview` | Render menu headers and settings, exercise sliders, test a private pasteboard and simulate 24 hours of timeline samples |
| `make zip` | Create an architecture-specific archive under `.build/` |

The [detector](Sources/Detector.swift) contains threshold logic. [Sampling](Sources/Sample.swift) and [system counters](Sources/SystemMetrics.swift) are separate from the [report formatter](Sources/Report.swift). Changes to alert rules should include a deterministic fixture in [DetectorTests.swift](Tests/DetectorTests.swift).

## Uninstall

Uncheck **Settings → Start at login** if enabled, choose **Quit Wisp**, and move `~/Applications/Wisp.app` to the Trash. To remove saved preferences as well, run `defaults delete com.mrlukowski.wisp` after quitting.

## License

[MIT](LICENSE) © 2026 mrlukowski.
