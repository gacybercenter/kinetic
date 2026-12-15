# osh-mariadb Formula

Installs the OpenStack-Helm MariaDB chart in `openstack` and sets the admin, SST, audit, and exporter passwords. Service charts (Cinder, Nova, Keystone, and the rest) read `osh:mariadb_admin` as the database admin password. This formula is what sets that password on the server.

`install.sls` is empty. `init.sls` includes `configure.sls`.

## What it does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`), which installs the `osh` Helm plugin and adds `openstack-helm`.
2. Installs release `mariadb` from chart `openstack-helm/mariadb` in namespace `openstack`. No chart version is pinned. Chart values are `osh:mariadb`. The values file is not kept. Helm waits, with a 300s timeout and a 10s interval. `wait` is left at the default, true.

Four `--set` pairs override the values dict. Usernames are fixed:

| user | password pillar |
| --- | --- |
| `root` | `osh:mariadb_admin` |
| `sst` | `osh:mariadb_sst` |
| `audit` | `osh:mariadb_audit` |
| `exporter` | `osh:mariadb_exporter` |

A missing key fails the render before Helm runs. Service database users (`cinder`, `nova`, `keystone`, and the rest) are created by those charts, not here.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-mariadb pillar='{"k8s": "<minion>"}'
```

That applies `formulas.osh-mariadb` on the named minion. Apply this before the service charts. They will not create the server.

## Pillar

```yaml
osh:
  mariadb_admin: ...
  mariadb_sst: ...
  mariadb_audit: ...
  mariadb_exporter: ...
  mariadb: {}          # chart values; --set wins for the four users above
```

`readme.md` in this directory is stale. It documents `osh_values:mariadb` and omits the `--set` passwords. The state reads `osh:mariadb`.
