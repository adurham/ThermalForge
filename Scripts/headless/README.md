# Headless fan control (no menu bar app, no login)

For a Mac with nobody logged in (a Mac Studio serving models). `thermalforge watch`
runs as a root LaunchDaemon and drives the fans from a profile file; it needs no
GUI session and no `thermalforge install` daemon.

- `smart.json` is the built-in Smart profile as a file (a test pins it to `FanProfile.smart`).
  A profile with id `smart` makes `watch` run the calibrated Smart controller. Without a
  calibration it falls back to Smart's default curve, silently.
- `exo.json` is the earlier hand-built curve, kept as a fallback: 58 C -> min RPM ... 92 C ->
  max, sqrt shape, 53 C release, ramp up 500 RPM/s, down 150 RPM/s on a 3625 RPM fan.
- `com.thermalforge.watch.plist` runs `smart.json` at boot and restarts it if it dies. It pins
  `HOME=/var/root` so the daemon and a root `thermalforge calibrate` use the same calibration file
  (`/var/root/Library/Application Support/ThermalForge/calibration.json`). To run `exo.json`
  instead, change the profile path in the plist.
- SIGTERM/SIGINT/SIGHUP hand the fans back to Apple before the process exits. A
  SIGKILL cannot be caught; launchd KeepAlive restarts the job and the loop takes the
  fans again.

Install (root):

    install -d -m 755 /usr/local/bin /usr/local/etc/thermalforge
    install -m 755 -o root -g wheel .build/release/thermalforge /usr/local/bin/thermalforge
    install -m 644 -o root -g wheel Scripts/headless/smart.json /usr/local/etc/thermalforge/smart.json
    install -m 644 -o root -g wheel Scripts/headless/exo.json /usr/local/etc/thermalforge/exo.json
    install -m 644 -o root -g wheel Scripts/headless/com.thermalforge.watch.plist /Library/LaunchDaemons/
    launchctl bootstrap system /Library/LaunchDaemons/com.thermalforge.watch.plist

Remove: `launchctl bootout system/com.thermalforge.watch && thermalforge auto`.

Calibrate (root, about 16 minutes at full CPU+GPU load; stop the watch daemon first, since the
calibrator drives the fans itself, and put it back afterwards):

    launchctl bootout system/com.thermalforge.watch
    env -u SUDO_UID -u SUDO_USER HOME=/var/root /usr/local/bin/thermalforge calibrate --mode standard
    launchctl bootstrap system /Library/LaunchDaemons/com.thermalforge.watch.plist

Run it as root with `SUDO_UID` unset, not under plain `sudo`: under sudo the result lands in the
sudo user's home, where the root daemon never looks. A good run prints six `NN C -> NN% fan speed`
lines; a run that cannot build a curve now says so and saves nothing.
