# k8s-vault Formula

Installs HashiCorp Vault and configures it as the KMS for Rook CSI volume encryption. Auto-unseal is whatever the chart values say. This formula does not set the seal. `orch/k8s-rook-vault.sls` initializes Vault and comments that Azure Key Vault does the unseal.

`init.sls` includes `configure.sls`, which includes `install.sls`. Applying `formulas.common.k8s-vault` runs both. Do not do that before Vault is initialized. `configure.sls` talks to the Vault API and needs the root token in Secret `vault-init`. The orchestration applies `install.sls` alone, initializes, then applies `configure.sls`.

`scripts/vault.sh` is not applied. The states replaced it.

## Install

1. Includes the Helm binary install. That include does not order the repo add.
2. Adds repo `hashicorp` at `https://helm.releases.hashicorp.com` and runs `helm repo update`.
3. Creates namespace `res-k8s:vault:global:namespace`.
4. Creates Certificate `vault-transport-cert`, secret `vault-transport-tls`, ClusterIssuer `cyberrange-ca-issuer`. CN is `vault.<namespace>.svc.cluster.local`. SANs are each name in `res-k8s:vault:nodes`, plus `vault` and `vault-internal` in that namespace. Duration 8760h, renew 720h before expiry. The issuer is fixed. cert-manager has to already have `cyberrange-ca-issuer`.
5. Installs release `vault` from `hashicorp/vault` at `res-k8s:vault:version`. Values are the whole `res-k8s:vault` dict, so `nodes`, `policies`, and `version` are sent to the chart as well. `--set image.tag=latest` wins over that dict. The values file is kept. Helm waits, 300s.

`global.namespace`, `version`, and `nodes` are required. A missing key fails the render.

## Configure

Address defaults to `k8s://<namespace>/vault:8200`. Override with `res-k8s:vault:addr`. The token is read at runtime from Secret `vault-init`. It is not rendered into the state.

1. ServiceAccount `res-k8s:vault:auth_sa`, default `rook-vault-auth`.
2. ClusterRoleBinding `vault-tokenreview-binding` to `system:auth-delegator` for that account. `clusterrolebinding_present` only accepts ServiceAccount subjects.
3. Long-lived token Secret `<sa>-token`. Kubernetes 1.24+ does not create that automatically.
4. Enables the `kubernetes` auth method and configures it from that token Secret.
5. Mounts a kv engine at `rook`. The state sets type `kv`. The encryption doc and the CSI config assume KV v2. The state does not pass `options.version=2`. If the mount comes up as v1, the CSI paths `rook/data/ceph-csi/*` do not match.
6. Writes policy `rook` from `res-k8s:vault:policies:rook`.
7. Kubernetes auth role named the namespace (usually `rook-ceph`). Bound accounts `rook-ceph-system` and `rook-ceph-osd`, policy `rook`, TTL 1440h.
8. Role `rook-ceph-csi`, bound to `rook-ceph-rbd-csi-ceph-com-ctrlplugin-sa` and `rook-ceph-rbd-csi-ceph-com-nodeplugin-sa`. Same policy and TTL. The KMS ConfigMap in `formulas/common/k8s-rook/pools.sls` uses this role name.
9. Policy `admin` from `res-k8s:vault:policies:admin`, AppRole `admin` (TTL 1h, max 4h), and Secret `vault-admin-approle` with the role id and secret id. The secret id is not printed.

The role accounts and the CSI account names are fixed. A chart that names those ServiceAccounts differently will not match.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-rook-vault pillar='{"k8s": "<minion>"}'
```

1. `install.sls`.
2. Waits up to 300s for a pod labeled `app.kubernetes.io/name=vault` in `rook-ceph` to be `Running`. The namespace is hardcoded. A different `global.namespace` makes this wait look in the wrong namespace.
3. `kinetic_vault.initialize` against `k8s://rook-ceph/vault:8200`, storing the root token and recovery keys in Secret `vault-init`. Also hardcoded to `rook-ceph`.
4. `configure.sls`.
5. `kinetic_vault.status`. Initialized and unsealed. It does not check the CSI role.

The wait accepts any Running pod with that label. It does not wait for all replicas, and it does not wait for Vault to listen on 8200. Initialize can run against a pod that is Running and not yet serving.

## Pillar

```yaml
res-k8s:
  vault:
    version: 0.28.0
    addr: k8s://rook-ceph/vault:8200    # optional
    auth_sa: rook-vault-auth            # optional
    nodes:
      - vault-0
      - vault-1
      - vault-2
    global:
      namespace: rook-ceph
    policies:
      rook: |
        path "rook/data/*" { capabilities = ["create", "read", "update", "delete", "list"] }
      admin: |
        path "*" { capabilities = ["create", "read", "update", "delete", "list", "sudo"] }
    # chart values are the rest of this dict: HA, raft, seal
```

The CSI policy paths in the encryption report (`rook/data/ceph-csi/*`, `rook/metadata/*`) belong in `policies.rook`. This formula does not ship a policy. A pillar policy that omits those paths leaves the CSI role unable to write passphrases.
