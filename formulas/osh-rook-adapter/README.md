# osh-rook-adapter Formula

Installs the OpenStack-Helm `ceph-adapter-rook` chart so the OpenStack services can use the Rook Ceph cluster. It does not install Rook, create a `CephCluster`, or create pools. Those are `formulas/common/k8s-rook`.

`install.sls` is empty. `init.sls` includes `configure.sls`. There is no pillar.

## What it does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`), which installs the `osh` Helm plugin and adds `openstack-helm`.
2. Installs release `ceph-adapter-rook` from chart `openstack-helm/ceph-adapter-rook` in namespace `openstack`. No chart version is pinned. No values dict is passed. The values file is kept. Helm waits, with a 300s timeout and a 10s interval. `wait` is left at the default, true.

One `--set` is the only chart input:

```text
ceph_cluster_namespace = rook-ceph
```

That namespace is fixed. A Rook cluster in another namespace is not selected. Glance, Cinder, and Nova still get their own `secret_uuid` from their formulas (`osh:libvirt_ceph_secret` and the encrypted variant). This chart does not set those.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-rook-adapter pillar='{"k8s": "<minion>"}'
```

That applies `formulas.osh-rook-adapter` on the named minion. Apply it after Rook is up and before the service charts that consume Ceph. The orchestration does not order those itself.
