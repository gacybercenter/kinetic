# osh-libvirt Formula

Installs the OpenStack-Helm Libvirt chart in `openstack` and injects the two Ceph secret UUIDs. It does not install Neutron, Open vSwitch, or Nova.

`install.sls` is empty. `init.sls` includes `configure.sls`.

## What it does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`), which installs the `osh` Helm plugin and adds `openstack-helm`.
2. Installs release `libvirt` from chart `openstack-helm/libvirt` in namespace `openstack`. No chart version is pinned. Chart values are `osh:libvirt:values`. The values file is not kept. `wait` is false, so the state returns when Helm accepts the release, not when the pods are Ready. The 300s timeout is set and unused.

Two `--set` flags override the values dict:

```text
conf.ceph.cinder.secret_uuid = osh:libvirt_ceph_secret
conf.ceph.cinder.external_ceph:secret_uuid = osh:libvirt_encrypted_secret
```

The second key is passed with the colon. Helm treats that as a nested key only if the chart values use that shape. A missing pillar key fails the render before Helm runs.

The comment above `install_libvirt` says Neutron is included and required, and that `install_neutron` blocks on `--wait`. None of that is in this file. There is no include of `formulas/neutron` and no require on `install_neutron`. Neutron's own formula also sets `wait: false`. `orch/k8s-osh-libvirt.sls` repeats the same claim, and says there is no standalone Neutron orchestration. `orch/k8s-osh-neutron.sls` is that file.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-libvirt pillar='{"k8s": "<minion>"}'
```

That applies `formulas.osh-libvirt` only. It does not deploy Neutron first.

`orch.k8s-osh-compute-kit` applies Libvirt after Open vSwitch and before Placement. Neutron is a later step, after Nova. That order matches the comment in the compute-kit file, not the comment in this formula.

The chart's compute-node pods expect `neutron-ovs-agent` and the OVS bridges already up. This formula does not enforce that. Apply Neutron and Open vSwitch first, or use the compute kit.
