# osh-memcached Formula

Installs the OpenStack-Helm Memcached chart in `openstack`. Service charts point oslo.cache at this release. This formula does not configure those clients.

`install.sls` is empty. `init.sls` includes `configure.sls`.

## What it does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`), which installs the `osh` Helm plugin and adds `openstack-helm`.
2. Installs release `memcached` from chart `openstack-helm/memcached` in namespace `openstack`. No chart version is pinned. Chart values are `osh:memcached`. The values file is kept. Helm waits, with a 300s timeout and a 10s interval. `wait` is left at the default, true. No `--set` overrides.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-memcached pillar='{"k8s": "<minion>"}'
```

That applies `formulas.osh-memcached` on the named minion. Apply this before the service charts that cache tokens against it.

## Pillar

```yaml
osh:
  memcached: {}    # chart values, passed through
```

`readme.md` in this directory is stale. It documents `osh_values:memcached`. The state reads `osh:memcached`.
