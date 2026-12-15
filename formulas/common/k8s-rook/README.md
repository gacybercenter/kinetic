# k8s-rook Formula

Installs the Rook operator, the Ceph CSI operator, a `CephCluster`, the CSI drivers, two RBD pools, and the matching StorageClasses. The cluster is a `CephCluster` CR, not the `rook-ceph-cluster` Helm chart. `cluster_old.sls` is the previous path and is unused.

`init.sls` includes `configure.sls` only. The cluster and the pools are separate applies. At-rest encryption is `at-rest-encryption.md`.

## What configure does

1. Adds repo `rook-release` at `https://charts.rook.io/release` and repo `ceph-csi-operator` at `https://ceph.github.io/ceph-csi-operator`.
2. Installs release `rook-ceph` from `rook-release/rook-ceph` in `res-k8s:rook:namespace`. Values are `res-k8s:rook:operator`. Helm waits, 300s.
3. Installs release `ceph-csi-operator` from `ceph-csi-operator/ceph-csi-operator` in the same namespace. Values are `res-k8s:rook:csi_operator`. The CSI release does not require the Rook release.

Neither release includes the Helm binary install. `cluster.sls` does. A minion without `/usr/local/bin/helm` fails the repo add.

## Cluster

`cluster.sls` includes the Helm binary install and creates one `CephCluster` named `rook-ceph`. These fields are fixed in the state, not read from pillar: `only_apply_osd_placement: true`, `metadata_device: nvme1n1`, dashboard on, monitoring off, toolbox on.

Pillar keys the state reads with `pillar['res-k8s']['rook']`:

| argument | pillar |
| --- | --- |
| namespace | `namespace` |
| ceph image | `ceph_image` |
| use all nodes / devices | `use_all_nodes`, `use_all_devices` |
| device filter | `device_filter` |
| resources | `resources` |
| placement | `placement`, via `placement_pillar: res-k8s:rook:placement` |
| network | `cluster.network.provider` and `cluster.network.addressRanges.public` / `cluster` |

A missing key fails the render. The README that used to live here called the image key `ceph_version` and put network under `network.public`. The state uses `ceph_image` and `cluster.network.addressRanges`.

## Pools

`pools.sls` writes ConfigMap `csi-kms-connection-details` in namespace `rook-ceph`. The object name argument is `rook-ceph-csi-kms-config`. The ConfigMap name is `csi-kms-connection-details`. Key `vault-kms` is a JSON object, not a string. Address `https://vault.rook-ceph.svc:8200`, role `rook-ceph-csi`, KV v2 mount `rook`, passphrase path `ceph-csi/`, `vaultDestroyKeys` true, `vaultCAVerify` false.

Then:

1. Release `ceph-csi-drivers` from `ceph-csi-operator/ceph-csi-drivers`, values `res-k8s:rook:csi_drivers`. Requires the KMS ConfigMap.
2. `CephBlockPool` from `res-k8s:rook:rbd_pool`. Namespace hardcoded `rook-ceph`. Failure domain `host`, size 3. Those two are not read from the pool spec.
3. StorageClass from `rbd_pool.class`.
4. The same pair from `res-k8s:rook:encrypted_rbd_pool`. Encryption is whatever that class's `parameters` say (`encrypted`, `encryptionKMSID`). This file does not set them.

Both pools wait on the CSI drivers. The encrypted pool does not wait on the plain pool. Pools do not wait on the cluster health. There is no `HEALTH_OK` check in this formula or in the orchestration.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-rook-cluster pillar='{"k8s": "<minion>"}'
salt-run state.orchestrate orch.k8s-rook-pools pillar='{"k8s": "<minion>"}'
```

`orch.k8s-rook-cluster` labels nodes matching `rook-rsc` with `role=rook-node` and `node-role.kubernetes.io/rook-node`, taints that key `NoSchedule`, labels nodes matching `storage` with `node-role.kubernetes.io/rook-osd-node` and `ceph-type=osd`, taints the OSD key, then applies `cluster.sls`. It does not apply the operator. Apply `formulas.common.k8s-rook` first, or the `CephCluster` CRD is missing.

`orch.k8s-rook-pools` applies `pools.sls` only. It does not require the cluster orchestration and does not check `ceph status`. `salt-run state.orch` is not the command. The runner command is `state.orchestrate`.

The command is wrong, and so is the claim that the cluster orchestration installs the operator, waits for `HEALTH_OK` (30 tries, 10s, 5 minutes), and then creates pools. Those states are not in the files.
