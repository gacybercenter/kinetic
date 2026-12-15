# osh-openvswitch Formula

Installs the OpenStack-Helm Open vSwitch chart in `openstack`. Neutron's OVS agent and Libvirt's compute pods expect these bridges. This formula does not install either of those charts, and it does not create bridges beyond what the chart values request.

`install.sls` is empty. `init.sls` includes `configure.sls`.

## What it does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`), which installs the `osh` Helm plugin and adds `openstack-helm`.
2. Installs release `openvswitch` from chart `openstack-helm/openvswitch` in namespace `openstack`. No chart version is pinned. Chart values are `osh:openvswitch:values`. The values file is not kept. Helm waits, with a 300s timeout and a 10s interval. `wait` is left at the default, true. No `--set` overrides.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-openvswitch pillar='{"k8s": "<minion>"}'
```

That applies `formulas.osh-openvswitch` on the named minion. The comment at the top of that file says Heat. The state id is `deploy_osh_openvswitch`.

`orch.k8s-osh-compute-kit` applies this first. Libvirt requires it. Neutron is a later step in that file, after Nova. Apply Open vSwitch before Libvirt and Neutron if you are not using the compute kit.

## Pillar

```yaml
osh:
  openvswitch:
    values: {}    # chart values, passed through
```
