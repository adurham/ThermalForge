# Headless fan control (no menu bar app, no login)

For a Mac with nobody logged in (a Mac Studio serving models). `thermalforge watch`
runs as a root LaunchDaemon and drives the fans from a profile file; it needs no
GUI session and no `thermalforge install` daemon.

- `exo.json` is a ThermalForge profile (same schema the app saves). It approximates a
  58 C -> min RPM ... 92 C -> max curve: sqrt shape from 58 C to 92 C, 53 C release,
  ramp up 500 RPM/s, ramp down 150 RPM/s on a 3625 RPM fan.
- `com.thermalforge.watch.plist` runs it at boot and restarts it if it dies.
- SIGTERM/SIGINT/SIGHUP hand the fans back to Apple before the process exits. A
  SIGKILL cannot be caught; launchd KeepAlive restarts the job and the loop takes the
  fans again.

Install (root):

    install -d -m 755 /usr/local/bin /usr/local/etc/thermalforge
    install -m 755 -o root -g wheel .build/release/thermalforge /usr/local/bin/thermalforge
    install -m 644 -o root -g wheel Scripts/headless/exo.json /usr/local/etc/thermalforge/exo.json
    install -m 644 -o root -g wheel Scripts/headless/com.thermalforge.watch.plist /Library/LaunchDaemons/
    launchctl bootstrap system /Library/LaunchDaemons/com.thermalforge.watch.plist

Remove: `launchctl bootout system/com.thermalforge.watch && thermalforge auto`.
