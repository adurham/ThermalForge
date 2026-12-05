# FORK.md — adurham/ThermalForge

What this fork carries that upstream ([ProducerGuy/ThermalForge](https://github.com/ProducerGuy/ThermalForge))
does not. Newest entry on top. Upstream `main` at the time of writing: `42bb534`
(v0.2.3 plus later commits); fork `main` is that plus the four code commits below and this file.

**Deploy from `main`.** Everything running on Adam's machines is built from this tree.

| Machine | What runs | Built from |
|---|---|---|
| MacBook Pro (M4 Max) | menu bar app + root daemon (`setup.sh`) | `af217d3` |
| Mac Studio 1, Mac Studio 2 (M4 Max, headless) | root LaunchDaemon `com.thermalforge.watch` | `8b53163` |

Not on `main`: `fix/slow-handoff-reply` (upstream PR #69, open) and `intel-phase1` (old, diverged).

---

## 2026-12-05 — Headless fan control for the Mac Studios (fork-only, not for upstream)

**Symptom.** The two Mac Studios serve models with nobody logged in. The control loop
(`ThermalMonitor`) lives in the menu bar app, so ThermalForge could not run there; the
Studios were driven by `smctld` (leaperone/smctl) with a hand-calibrated "exo" curve.
`thermalforge watch` could run a loop from a terminal but only knew four built-in
profiles, and on SIGTERM (launchd stop, bootout, reboot) it died with the fans still
pinned at their last manual target.

**Fix** (`8b53163`).
- `thermalforge watch --profile-file <json>` loads a `FanProfile` from a file instead of a built-in.
- `--quiet` logs a line on a state change and once a minute, so a launchd log stays small.
- SIGINT, SIGTERM and SIGHUP all hand the fans back to Apple (`resetAuto`) before exiting. They are dispatch sources, not a `signal()` handler, so the reset does not run in signal context.
- `Scripts/headless/`: `exo.json` (58 °C start, 53 °C stop, 92 °C ceiling, sqrt curve, 2 s sustained trigger, ramp up 500 RPM/s and down 150 RPM/s on a 3625 RPM fan), `com.thermalforge.watch.plist` (RunAtLoad, KeepAlive, log `/var/log/thermalforge-watch.log`) and install notes.
- `HeadlessProfileTests` pins the shipped profile: it must decode, and at 65/72/78/85 °C it must command at least the RPM smctld's curve did (1500/2100/2700/3200). 174 tests pass.

**Live evidence** (both Studios, 2026-12-05).
- Writing 1800 RPM to both fans, then `auto`, worked on both.
- Foreground dry run under an 8-process niced CPU burn: Studio 1 peaked at 64 °C / 1425 RPM, Studio 2 at 67 °C / 1668 RPM. Zero `SAFETY` states on either.
- `kill -TERM` returned both fans to `auto` on both hosts.
- Daemon running under launchd on both (`state = running`, never exited); smctld stopped and `launchctl disable`d (its plist and `/etc/smctl/config.toml` are untouched).

**Limits, honestly.**
- The 72–92 °C part of the curve has never run on real hardware: the burn topped out at 67 °C. Only the arithmetic and the fan write path are verified.
- Between 58 °C and about 62 °C the curve asks for less than the fan minimum, so the code clamps to the minimum (about 1000 RPM). The fans can flip between auto and manual around 58 °C; the RPM is the same either way, but it is not smooth.
- Neither Studio has been rebooted since the cutover, so "only `com.thermalforge.watch` comes up at boot" is expected, not observed.
- SIGKILL can't be caught. launchd restarts the job and the loop takes the fans again; the gap is the restart throttle (about 10 s).
- The same `SafetyGovernor` as the MacBook runs here (macOS thermal pressure is the primary trip). On a headless host nothing is watching its log.
- The curve is tuned for these two Studios. Another model needs its own calibration.

**Install / roll back** — root, from a checkout of `main` with `swift build -c release` done. Full steps in `Scripts/headless/README.md`.

```
# roll back to smctld
sudo launchctl bootout system/com.thermalforge.watch
sudo launchctl disable system/com.thermalforge.watch
sudo /usr/local/bin/thermalforge auto
sudo launchctl enable system/one.leaper.smctl.daemon
sudo launchctl bootstrap system /Library/LaunchDaemons/one.leaper.smctl.daemon.plist
```

## 2026-10-31 — Menu bar redraw coalescing and a 1 Hz tick on battery (`f490bd6`, `af217d3`)

**Symptom.** Idle CPU: the menu bar label was re-published and re-snapshotted by AppKit
every 500 ms with identical content (measured at about 13 % of a core), and the 10 Hz
thermal tick kept reading the SMC on battery.

**Fix.** `MenuBarLabelGate` publishes the label only when the rounded temperature, the
monitor state or the daemon badge changes (or while the dropdown is open). The thermal
tick drops to 1 Hz on battery and returns to the configured cadence on AC; every
seconds-based window is driven by elapsed time, so a cadence change does not rescale a
trigger. Tests: `MenuBarLabelGateTests`, `PowerSourceCadenceTests`.

**Limits.** Not proposed upstream yet. The battery tick is a MacBook concern; the
Studios have no battery.

## 2026-10-11 — M4-class safety floor (`e1c16ed`; upstream PR #68, open)

**Symptom.** On M4 Max, hotspot keys read 96–113 °C under sustained load while macOS
stays nominal. The old floor compared the peak of all TC/Tp/TG/Tg keys to 95 °C while a
below-max hold was active, so every manual hold was overridden to max within seconds.

**Fix.** `SafetyGovernor`: macOS thermal pressure is the primary signal; per-class
backstops (hotspot 118 °C / 10 s judged by the second-highest key, structure 95 °C / 30 s,
battery 50 °C / 60 s); readings outside 1–130 °C are dropped; latch on a trip and clear
only at nominal pressure with every class 10 °C below threshold; three trips in 10
minutes leave the fans with Apple. Tests: `SafetyGovernorTests`.

**Limits.** Calibrated on a MacBook Pro 14" M4 Max. The headless profile above relies on
it. If upstream squash-merges PR #68, expect a conflict on this commit at the next sync:
keep upstream's version.

---

## Syncing with upstream

```
git remote add upstream https://github.com/ProducerGuy/ThermalForge.git   # once
git fetch upstream
git merge upstream/main
```

Resolve in favor of upstream when it has taken a change listed above (PR #68). Keep this
file's entries, and re-check the table at the top.
