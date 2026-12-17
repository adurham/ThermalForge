# FORK.md — adurham/ThermalForge

What this fork carries that upstream ([ProducerGuy/ThermalForge](https://github.com/ProducerGuy/ThermalForge))
does not. Newest entry on top. Upstream `main` at the time of writing: `42bb534`
(v0.2.3 plus later commits); fork `main` is that plus the code commits below and this file.

**Deploy from `main`.** Everything running on Adam's machines is built from this tree.

| Machine | What runs | Built from |
|---|---|---|
| MacBook Pro (M4 Max) | menu bar app (Smart, calibrated on `TCMb`, instant switch-off: its calibration predates `stopDwellSeconds`) + root daemon, both signed | `43135d4` (code = `e43520b`; rebuilt + signed 2026-12-17 13:26; signed `thermalforge` sha256 `1759287c7e669cef…`, app bundle `com.thermalforge.app` signed) |
| Corporate MacBook Pro (M4 Pro, `mlhvyy0pwxmn`, macOS 27.2.1) | menu bar app (Smart, calibrated on `TCMb`, dwell switch-off) + root daemon, both signed | `43135d4` (code = `e43520b`; signed 2026-12-17 13:30; signed `thermalforge` sha256 `b346d5cc8dcc3538…`, app bundle `com.thermalforge.app` signed) |
| Mac Studio 1, Mac Studio 2 (M4 Max, headless) | root LaunchDaemon `com.thermalforge.watch`, Smart profile, calibrated (peak metric, instant switch-off), signed | `43135d4` (code = `e43520b`; signed `thermalforge` sha256 `8d5773b1546a6876…`, installed 2026-12-17 13:24 / 13:25); `smart.json` + plist from `main`; previous (unsigned) binary at `/usr/local/bin/thermalforge.prev` |

**Signed since 2026-12-17.** Every installed ThermalForge binary and app bundle is signed with Adam's
personal Apple Developer ID Application certificate `Developer ID Application: ADAM MICHAEL DURHAM
(486RRY789Y)` (team `486RRY789Y`, hardened runtime + secure timestamp, `codesign --force --options
runtime --timestamp`). Signing happens on the personal MacBook in the GUI session (its login keychain
holds the key; `codesign` over ssh fails `errSecInternalComponent`) via the one-shot LaunchAgent
helper `~/tf-sign/sign-gui.sh`; the corp Mac's and the Studios' artifacts are signed there and copied
back. Bare binaries keep identifier `thermalforge`; the app bundle is identifier
`com.thermalforge.app`. The signed app bundle the laptops install is assembled at
`.build/ThermalForge.app` (not `.build/release/ThermalForgeApp`, which stays the unsigned build
input). Check with the fleet check (it now also requires the Developer ID authority); procedure is in
`~/.hermes/scripts/thermalforge/README.md`.

**Keep every machine on `main`.** After a push to `main`, rebuild, sign and reinstall on all four (see
`~/.hermes/scripts/thermalforge/README.md`; Studios: swap `/usr/local/bin/thermalforge`, restart
`com.thermalforge.watch`; laptops: `thermalforge install` plus the signed `.build/ThermalForge.app`
bundle, then `open -g -a /Applications/ThermalForge.app`). 2026-12-07: all four brought to `e43520b`;
the daemon, CLI and app binaries on each laptop were checked byte-for-byte against the build in its
checkout. 2026-12-17: signed with the Developer ID and installed on all four (MacBook 13:26, corp
13:30, Studio 1 13:24, Studio 2 13:25); macOS 27.3 all four, daemons running, apps relaunched, no
calibration or profile data touched.

Not on `main`: `intel-phase1` (old, diverged).

**Relaunching the app after `setup.sh`:** use `open -g -a /Applications/ThermalForge.app`, never
`open -g -j`. On 2026-12-05 two redeploys relaunched it with `-j` (launch hidden); the app ran and
macOS logged the menu bar click reaching it, but the menu never opened. Quitting it and relaunching
with plain `-g` fixed it (confirmed by Adam's click, not by any log). `-g` alone does not take
focus. The cause is inferred from that one before/after, not traced in the code.

---

## 2026-12-07 — Corporate MacBook Pro M4 Pro: installed, calibrated, and a switch-off that does not hunt (`39f2a5f`, `c466e35`)

**Install.** The machine already ran an October upstream build (daemon and app, 24 `Fan command failed ... closed` errors a day). Updated to fork `main`: daemon and CLI by `thermalforge install` in one root step (the corp Mac's `sudo` takes a forwarded SSH agent key through `pam_ssh_agent`; the 1Password approval was the gate), app bundle rebuilt, old binary, plist and app kept in `~/thermalforge-backup-20261207`. The checkout at `~/repos/ThermalForge` is a clone of the fork (public https works; `git@github.com` also works with Adam's key).

**Symptom.** The first sweep-based calibration made Smart flip the fans on and off 9 times in 4 minutes under a moderate load (2 busy loops).

**Cause.** `thermalforge sweep`'s default load barely warms an M4 Pro: 12 threads read `TCMb` 51 °C at full fans (6 `awk` loops read 80+), so the calibration spanned 51-65 °C, inside the fans-off idle noise band (`TCMb` 52-64 °C). The table went 86 % -> 99 % fan across Smart's switch-on point, and Smart's switch-off was instant (below the stop point and not rising), so full fans took the sensor under the stop point in seconds and Smart shut off again. A table only works if full fans under the sweep load land between Smart's switch-off and switch-on points, so the minimum fan sits at the temperature the machine idles at.

**Fix.**
- `thermalforge sweep --sensor TCMb --target 62 --heavy`: picks the heaviest load whose sensor reads within 2 °C of the target at full fans (finer thread steps; an SIMD FMA kernel, throughput-bound instead of latency-bound). The default sweep is unchanged.
- `CalibrationData.stopDwellSeconds` (optional; `calibrate-from-sweep` sets 60): Smart smooths the control temperature (6 s time constant) and switches the fans off only from the minimum fan speed, after 90 s on and 60 s continuously under the stop point. Calibrations without the field keep the instant switch-off, so the Studios and the MacBook calibration are unchanged.
- `calibrate-from-sweep --idle-from <csv>`: take Smart's switch-on/off points from another recording's idle phase. The second sweep started soon after another run, so its own idle capture read 40 °C (the machine still cooling) and would have put the switch-on point at 44 °C, under idle; the idle phase of the first sweep (`TCMb` p95 61.5 °C) was used. The command now warns when the idle capture reads under 45 °C.

**Evidence** (`docs/data/*corp*`).
- Second sweep (6 threads of the FMA kernel, ladder chose 6 of 1,2,3,4,6,8): `TCMb` 63.0 / 64.8 / 67.6 / 72.7 / 84.2 °C at 100 / 80 / 60 / 45 / 23 % fans, noise 0.9 °C, drift +3.8 °C over the run. Resulting table: 60 °C -> 23 %, 65 -> 45 %, 70 -> 70 %, 75 -> 83 %, 80 -> 92 %, 85 -> 100 %; Smart on at 65 °C, off at 60 °C.
- Trial on the real app: moderate load (2 `awk` loops, 4 min): 1 fan transition (the initial switch-on), fans 1,700-4,000 RPM, `TCMb` 52-74 °C (9 transitions before). Heavy load (6 loops, 2.5 min): 0 transitions, fans 5,300-5,800 RPM, `TCMb` 78-82 °C, CPU speed limit 100 throughout. Cool-down: fans ramped to 1,350 RPM and went back to Apple about 60 s after `TCMb` fell under 60 °C; 1 transition.
- 209 tests pass. No app errors since the install.

**Limits, honestly.**
- The calibration is anchored to a 6-thread FMA load; the table is a temperature-to-fan map for that load, as everywhere in this fork. Loads that are much heavier than the heavy trial sit at the top of it (100 % fans from 85 °C).
- The drift check read +3.8 °C: the 100 % point was still soaking, so the table is a few degrees optimistic at the cool end.
- Loads and traffic of a real work day were not replayed; the two trials are the evidence. The moderate case could still produce a slow cycle (fans at the minimum between runs of a periodic job), bounded by the 90 s on-time and 60 s dwell.
- The new switch-off is in the app, not the daemon; the corp daemon is the earlier `main` build.
- The corp Mac's `sudo` still carries the `pam_ssh_agent` line (`/opt/homebrew/lib/libpam_ssh_agent.so file=~/.ssh/authorized_keys`) that was removed from the personal MacBook on 2026-10-18 as a privilege-escalation risk (a user-writable Homebrew library loaded into setuid `sudo`). It is how root was reached here. Left as found; it is a managed machine and Adam's call.
- **Roll back:** `rm ~/Library/Application\ Support/ThermalForge/calibration.json; defaults write com.thermalforge.app selectedProfile balanced; pkill -x ThermalForgeApp; open -g -a /Applications/ThermalForge.app`. Full restore of the October install: copy `~/thermalforge-backup-20261207/{thermalforge,ThermalForge.app}` back with a root step.
- **Redo it:** quit the app; `thermalforge sweep --sensor TCMb --target 62 --heavy --ladder-seconds 75`; `thermalforge calibrate-from-sweep <csv> --sensor TCMb --idle-from <an earlier recording with a steady idle>`; rebuild the app bundle; relaunch with `open -g -a`.

---

## 2026-12-05 — MacBook calibrated from a fixed-load sweep, on `TCMb` (`f38a282`, `cbac31e`)

**Symptom.** `thermalforge calibrate` could not calibrate the MacBook Pro M4 Max (five attempts, see the entry below), and Smart there ran its default curve with fans on at idle.

**Cause.** The calibrator decides from the hottest `TC*`/`Tp*` key. On this machine the `Tp*` per-core keys cycle between real readings, every key at exactly 40.0 (a core that is idle), and missing from the snapshot, and the readings in the first seconds after the fans spin up are far hotter than the plateau. A rise-rate load search plus "wait until that key stabilizes" cannot work on it.

**Fix.**
- `thermalforge sweep` (new): runs as the user through the daemon (supervised holds, so the heartbeat watchdog returns the fans to Apple within ~15 s if it dies; the daemon's thermal floor stays armed). Quit the menu bar app first. 60 s idle capture, a thread ladder at 100 % fans (1, 2, 4, 8, 12; keeps the heaviest step with nominal thermal pressure and a hotspot median under 100 °C), then a fixed 180 s dwell at 100 / 80 / 60 / 45 / 30 % fans and a repeat at 100 %. Logs every temperature key, both fans' RPM and thermal pressure at 2 Hz. A hotspot at 105 °C for 5 s, or serious pressure, stops it with the fans at maximum.
- `thermalforge calibrate-from-sweep <csv> --sensor TCMb` (new, no sudo): median of the sensor over the last 60 s of each dwell, the same table builder as `calibrate` (now `CalibrationCurve`), switch-on and switch-off from the idle capture (95th percentile + 3 °C, 5 °C apart). The calibration records `metric: key:TCMb`, `floorTemp`, `stopTemp`.
- Smart reads the named sensor (folded with the GPU peak) only when the loaded calibration names one. Guards: a valid hotspot at 95 °C or more in the last 10 s raises the control temperature to at least 80, at 105 °C or more to 100 (fans to maximum); the sensor missing for 10 s hands the fans back to Apple. Every existing calibration has no metric and behaves exactly as before.
- Reproduce the metric choice with `Scripts/analyze_sweep.py docs/data/sweep-macbookpro-m4max-20261205.csv`.

**Evidence.**
- Sweep (12 busy threads, last 60 s of each dwell): `TCMb` 64.2 / 67.0 / 71.8 / 80.2 / 90.3 °C at 100 / 80 / 60 / 45 / 30 % fans; every candidate sensor rose monotonically as the fans dropped. Fan authority over noise (change from 100 % to 30 % divided by the worst median absolute deviation in a window): `tp_median` 24.9, `TCDX` 24.8, `gpu_max` 23.8, `TCMb` 20.9, `top3_mean` 8.8, `hotspot_max` 7.9. `TCMb` was chosen over `TCDX` for its larger range (26.1 vs 24.8 °C), and both are `TC*` keys that never dropped out; `--sensor TCDX` is a one-flag change.
- Resulting table: 65 °C → 35 % fan, 70 → 62 %, 75 → 75 %, 80 → 84 %, 85 → 92 %; Smart on at 64 °C and off at 59 °C (idle `TCMb` 55.5-60.8 °C with fans off).
- Three bounded live trials on the real app (`docs/data/trial-...-3workers.csv` is the third): the first two aborted on limits that were set too tight (a heavy 12-thread load takes this chip to 100-110 °C in seconds; with 8 heavy threads `TCMb` read 103-105 °C at maximum fans with no CPU throttling). The third, 3 heavy threads for 5 minutes then 4 minutes idle: Smart engaged about 15 s after the load started, fans 6,000-7,900 RPM (median 6,606), `TCMb` 62-83.5 °C, hotspot at most 97 °C, CPU speed limit 100 throughout; after the load ended Smart switched off within about 20 s, Apple's auto held 2,320 RPM for about 80 s and then the fans stopped.

**Limits, honestly.**
- The sweep's load was much lighter than a heavy floating-point busy loop: 12 sweep threads at full fans read `TCMb` 64 °C, while 8 `awk` sin/cos workers at full fans read 105 °C. (Likely the sweep loop's value decays toward zero; not checked.) So the table describes a light-to-moderate load, and heavier loads sit at the top of it: 100 % fans at 90 °C and above.
- Each dwell was still warming when it ended (`TCMb` at 30 % fans rose from 81.6 to 91.5 °C inside its dwell), so the table is optimistic at the low fan levels; the table's built-in mirror (it asks for more fan than merely holding) makes up for some of it. The run stopped at the 30 % level on its 105 °C hotspot limit, so there is no drift check.
- Under heavy load `TCMb` itself swings 62-83 °C within seconds as threads move between cores, so the fan RPM wobbles about ±600 around its median; the ramp-down governor smooths it.
- Fans run at about 84 % under a sustained heavy load, and are off at idle (the default curve kept them on at idle).
- Not shadow-tested or replayed against logs (the plan called for both); validated by the three live trials only. Legacy-calibration parity is by construction (the new paths are gated on the calibration naming a sensor, and `floorTemp`/`stopTemp` default to 53/50) plus a decode test, not by a replay.
- The root daemon is unchanged (`a210a9d`); the new app is installed from `cbac31e`. The Studios run the same `main` build (`c3af700`) as their `watch` binary since 2026-12-05 18:08 (Studio 1) and 18:13 (Studio 2): each daemon was restarted cleanly, and under a 90 s load of 6 busy workers both engaged Smart on their existing peak-metric calibration at 75 °C with fans around 2,100-2,900 RPM and switched off within 40 s of the load ending, as before; no `SAFETY` lines.
- **Roll back:** `rm ~/Library/Application\ Support/ThermalForge/calibration.json; pkill -x ThermalForgeApp; open -g -a /Applications/ThermalForge.app` returns Smart to its default curve. The previous app bundle is at `~/ThermalForge.app.bak-20261205`.
- **Redo it:** quit the app, `thermalforge sweep`, then `thermalforge calibrate-from-sweep <csv> --sensor TCMb`, then `open -g -a /Applications/ThermalForge.app`.

---

## 2026-12-05 — Smart on the Studios, calibrated; calibration fixes; the MacBook can't be calibrated (`06696f9`, `7c76bf0`, `ad58f5d`, `e904463`)

**Symptom.** Adam asked for a calibration and Smart mode on all three machines. The Studios ran the
hand-built `exo.json` curve; the MacBook runs Smart on its default curve.

**Fix.**
- `Scripts/headless/smart.json` (the built-in Smart profile as a file; `HeadlessProfileTests` pins it to `FanProfile.smart`) and a plist that runs it, with `HOME=/var/root` so the daemon and a root `thermalforge calibrate` share one calibration file. `exo.json` stays as the fallback.
- Calibrator, so a failed run can't pass for a good one: it refuses to save a curve that fails `validationError` (before, a sweep with one data point saved an empty `calibration.json` and printed "Calibration complete", after which Smart silently used its default curve); it starts the stress after the fans are set; it decides on a median of the last five peak readings and needs three consecutive hot readings for the 90 °C abort; it line-buffers stdout; it logs the sensor key when the peak reads 80 °C or more. `PeakTempFilterTests` pins the real flicker sequence.

**Live evidence.**
- Studio 1 (16 min) and Studio 2 (14 min) calibrated cleanly, six points each (60/65/70 °C → 47 %, 75 °C → 56 % / 64 %, 80 °C → 77 % / 80 %, 85 °C → 100 %), and both watch daemons switched to Smart afterwards (`runs = 1`). Both ran the calibrator build from before these fixes; the refuse-to-save guard was not needed there.
- MacBook Pro M4 Max: four calibration attempts, none produced a curve. The guard did its job each time (`nothing was saved`, no `calibration.json`, Smart unchanged).

**Limits, honestly.**
- **(Superseded by the sweep entry above.) The MacBook cannot be calibrated by `thermalforge calibrate` as designed.** The sweep's peak is the maximum over every `TC*`/`Tp*` key. With one stress thread at full fans, key `Tp06` (a per-core hotspot) read 85, 94.4, 91.9 and 94.6 °C, so the 84 °C ceiling is crossed on the first fan level and the sweep ends with one point. The median filter does not help: the readings really are that high. Fixing it means a different ceiling or a different sensor for the sweep, and the live Smart controller reads the same peak, so the two would have to change together.
- **Tried and abandoned (2026-12-05): a robust metric.** Sampled twice a second, this MacBook's `Tp*` keys cycle between real readings (the hotspot bouncing 62-77 °C), all but three keys reading exactly 40.0, and most keys missing from the snapshot, so the peak swings 55 <-> 78 °C every few seconds. A `RobustCPUTemp` (hold each key's last real reading across a dropout, mean of the three hottest, 3 s smoothing, recorded in the calibration as `metric: robust`, read live by Smart only for such a calibration) passed 189 tests but failed on the machine: the calibrator's load-finding step measures a 10 s rise, the smoothed metric made that signal weak and late, and it raised the load to 0.5 with the fans on Apple's own curve until the CPU read 104-108 °C. Closing the Terminal window did not stop the root script (sudo ignored the hangup), and the daemon was left unloaded until a second Touch ID run bootstrapped it. The code is kept as a local branch `wip/robust-metric-1707` in the MacBook's `~/repos/ThermalForge`, not on `main`. The finding that matters is the sensor behaviour: Smart's own live peak flickers the same way on this machine, which is a likely source of noise in its rate-of-change boost.
- Until the sweep entry above, the MacBook ran Smart's default curve.
- The median filter, the stress-after-fans order and the key logging are unverified on a run that completes; the Studios finished before they landed.
- Smart on the Studios is untested above ~63 °C at its fan outputs. Compare its temperatures under sustained inference with `exo.json` before trusting it for a long run.
- The Studios' running binary is `8b53163`; the calibrator fixes are in `main` but not installed there (the watch daemon does not use them).
- If calibration data is ever wrong, `thermalforge calibrate --reset` clears the invoking user's file; for the Studios the file is under `/var/root`, so remove it as root.

---

## 2026-12-05 — MacBook daemon: upstream PR #69 merged, and SIGPIPE can no longer kill it (`b8dadd6`, `a210a9d`)

**Symptom.** On the MacBook the app logged `Fan command failed: setRPM — closed` 22 times on
Dec 3, 38 on Dec 4 and 44 on Dec 5. On Dec 5 launchd also logged
`exited due to SIGPIPE | sent by thermalforge` twice (11:37:53 and about 11:40:45 CST) and
respawned the daemon each time, which resets the fans to auto.

**Cause.**
- `closed`: the first manual fan takeover on an M4 can take several seconds (firmware
  unlock, retries). The client's 2 s read timeout expired mid-takeover, so the command
  landed (the daemon logged `outcome=ok`) but the app reported a failure. The server's 5 s
  request deadline could also pull the reply out from under a slow takeover. That is
  upstream PR #69 (`fix/slow-handoff-reply`, `d379e86`), now merged into `main`.
- SIGPIPE: **the writing call was not found.** Each kill came right after a slow takeover
  whose client had already given up, so the trigger is probably the same one, but every
  socket the daemon writes to already sets `SO_NOSIGPIPE` and the unit tests cannot
  reproduce it.

**Fix.**
- Merge of `fix/slow-handoff-reply` (hardware verbs get a 30 s client budget; the server's
  request deadline stops counting firmware time; the reply write has its own deadline).
- `DaemonServer.guardAgainstSIGPIPE()`: the daemon ignores SIGPIPE process-wide, and a
  dispatch source logs `SIGPIPE swallowed (a write reached a closed peer)` each time one
  would have been raised, so it is counted instead of lost. The daemon spawns no children,
  so the ignored disposition has nothing to leak into. Test: a raised SIGPIPE is logged and
  the process survives (177 tests pass).

**Live evidence** (MacBook, 2026-12-05 14:15 CST).
- New daemon pid 6444, binary identical to the build, `runs = 1`.
- The first fan takeover after the redeploy (20:16:21 UTC) logged no error; the one before
  it, on the old build, had failed twice with `closed`.

**Limits.**
- Minutes of evidence, not a period. Judge it on a full day: the error counts above are
  per day. `grep -c "closed" ~/Library/Logs/ThermalForge/thermalforge-<date>.log` should
  stay at 0, and `log show --last 1d --predicate 'eventMessage CONTAINS "SIGPIPE swallowed"'`
  shows any swallowed signal.
- The SIGPIPE source is still unknown. If `SIGPIPE swallowed` appears, something is still
  writing to a closed descriptor; the guard only stops it from being fatal.
- The Studios run `watch` directly against the SMC with no socket, so none of this applies
  to them.
- If upstream squash-merges PR #69, expect a conflict on `b8dadd6` at the next sync: keep
  upstream's version.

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
