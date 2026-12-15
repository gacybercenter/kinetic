# osh-helm-repos Formula

Installs Helm, the OpenStack Helm plugin, and the `openstack-helm` chart repo. It does not install a service. Cinder, Glance, Heat, Horizon, Keystone, Neutron, Nova, and Libvirt include `configure.sls` so a service apply also runs this.

`configure.sls` includes `install.sls`. `init.sls` includes `configure.sls`. There is no pillar.

This is not `formulas.osh-endpoints`. That orchestration state is named `deploy_osh_helm_repos` and only creates the namespace and node labels.

## What it does

1. Includes `formulas/common/helm/install`, then a `test.nop` that requires that SLS. Helm is a host package, not a chart.
2. Installs the plugin from `https://opendev.org/openstack/openstack-helm-plugin`. The comment calls it `helm-git`. `helm plugin list` reports it as `osh`. The `unless` skips the install when any listed plugin line contains `osh`.
3. Adds repo `openstack-helm` at `https://tarballs.opendev.org/openstack/openstack-helm`. No username or password. `update_cache` is left at the state default, true, so the cache is refreshed after the repo is added.

The plugin install does not require the repo, and the repo does not need the plugin to add this tarball URL. Both require the Helm nop. A later `openstack-helm/<chart>` install fails if this formula has not run, or if the cache is stale and a pinned chart version is missing.

Fluent Bit and Fluentd use the same repo and do not include this formula. Apply it first, or apply a service that does.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-helm-repos pillar='{"k8s": "<minion>"}'
```

That applies `formulas.osh-helm-repos` on the named minion. The charts are installed by the service formulas, not here.
