# vbmc Formula

Installs [VirtualBMC](https://docs.openstack.org/virtualbmc/) into `/opt/virtualbmc` and runs `vbmcd`. It does not register any BMC. `formulas/bmo/install.sls` includes this file. Domain registration is in `formulas/bmo/configure.sls`. There is no pillar and no orchestration file.

## What it does

1. Installs `python3-pip` and `python3-virtualenv`.
2. Creates a virtualenv at `/opt/virtualbmc` with `/usr/bin/python3` and `system_site_packages: False`.
3. `pip install virtualbmc` into that virtualenv. No version pin. A later apply does not upgrade an install that is already present.
4. Creates `/etc/virtualbmc` (`root:root`, `755`) and writes `/etc/virtualbmc/virtualbmc.conf`.
5. Writes `/etc/systemd/system/vbmcd.service`, reloads systemd when that unit changes, and enables `vbmcd`.

The config is hardcoded:

```ini
[default]
config_dir = /etc/virtualbmc
pid_file = /var/run/vbmcd.pid
auto_start = true

[log]
debug = true
logfile = /var/log/vbmcd.log

[ipmi]
session_timeout = 30
```

`debug = true` is always on. Nothing rotates `/var/log/vbmcd.log`.

The unit runs `/opt/virtualbmc/bin/vbmcd --foreground` as root, `After=network.target libvirtd.service`, `Restart=on-failure`. This formula does not install libvirt. `After=` only orders the unit if `libvirtd.service` exists; it does not pull it in. The unit sets `VIRTUALBMC_CONFIG=/etc/virtualbmc/virtualbmc.conf` but does not pass `--config`. `vbmcd` reads `/etc/virtualbmc/virtualbmc.conf` because that is the default path, not because of the environment variable.

`vbmcd_service` requires `systemd_daemon_reload`. That reload is `onchanges` on the unit file, so it is a no-op when the unit is unchanged. The service also watches the unit, the config, and the reload command, and restarts when one of those changes.

This formula does not open a port. IPMI listeners are per domain and are created by `vbmc add`.

## Apply

```bash
salt '<minion>' state.apply formulas.common.vbmc
```

Package names and interpreter paths assume a Debian or Ubuntu minion.

## Consumer

`formulas/bmo/configure.sls` adds one VirtualBMC per virtual baremetal host:

```text
/opt/virtualbmc/bin/vbmc add \
  --libvirt-uri <bmh[name].connection> \
  --username ADMIN \
  --password <ipmi-password> \
  --address 127.0.0.1 \
  --port <bmh[name].connection-port> \
  <name>
/opt/virtualbmc/bin/vbmc start <name>
```

The `unless` is `vbmc show <name>`. A domain that already exists is left alone. A later password, port, or libvirt URI change is not applied. The username is hardcoded to `ADMIN`. The listener is `127.0.0.1` only. Domain config files land in `/etc/virtualbmc` next to `virtualbmc.conf`. This formula only manages `virtualbmc.conf`, so those files are not overwritten.
