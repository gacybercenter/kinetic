# k8s-certmanager Formula

Installs cert-manager and trust-manager, creates the issuers from pillar, and builds the CyberRange CA that other formulas mount as `res-k8s:rsc-cert-ca`. It does not install Helm. `formulas/common/helm` has to have run, or the binary is already at `/usr/local/bin/helm`.

`init.sls` includes `configure.sls`. `configure.sls` includes `install.sls`.

## What it does

1. Adds the Jetstack Helm repo (`https://charts.jetstack.io`) and refreshes the cache.
2. Installs release `cert-manager` from `jetstack/cert-manager` in namespace `cert-manager`. Chart values are `res-k8s:cert-manager`. Helm waits, 300s timeout, 10s interval. `wait` is left at the default, true.
3. Installs release `trust-manager` from `oci://quay.io/jetstack/charts/trust-manager` in the same namespace, after cert-manager. Values are `res-k8s:trust-manager`.
4. Creates one issuer per entry in `res-k8s:issuers`. Kind defaults to `Issuer`. Spec defaults to `{}`. The name defaults to `unknown-issuer` if the entry has none, so two incomplete entries collide on that state id.
5. Creates Certificate `ca-cyberrange-cert` in `cert-manager`, secret `ca-cyberrange-secret`, signed by ClusterIssuer `selfsigned-issuer`. CN `CyberRange CA Certificate`, duration 8760h, renew 720h before expiry, `is_ca: true`.
6. Creates ClusterIssuer `cyberrange-ca-issuer` whose CA is that secret.
7. Copies `ca.crt` from the secret into ConfigMap `cyberrange-ca`.
8. Creates a trust-manager Bundle named `res-k8s:rsc-cert-ca:name`. Sources are that ConfigMap key `ca.crt` plus trust-manager's default OS CAs. The target key is `ca.crt`. Workloads in other namespaces (Run:ai, Keystone) read the copied ConfigMap, not this secret.

The namespace `cert-manager` is fixed. This formula has no `namespace_present` state.

`pillar.get('res-k8s:issuers')` is set and never used. The loop reads `pillar['res-k8s']['issuers']`. A missing key fails the render.

The CA certificate does not require the issuer loop. `selfsigned-issuer` has to be one of those pillar entries, and it has to exist before the Certificate is created. Nothing in this file orders those two. A first apply can race.

The ConfigMap data is read with `kinetic_k8s.get_secret_value` while the SLS is rendering. On a first apply the secret does not exist yet, so `ca.crt` is empty and the Bundle copies an empty chain. A second apply, after cert-manager has filled the secret, is what actually publishes the CA.

The Bundle does not require the trust-manager release. Including `install.sls` does not order states. The Bundle CRD may not exist yet on a first apply.

`formulas/bmo` includes `install.sls` only. That gets the two releases and skips the issuers, the CA, and the Bundle.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-certmanager pillar='{"k8s": "<minion>"}'
```

That applies `formulas.common.k8s-certmanager.configure` on the named minion. The comment says step 2. There is no step 1 in that file.

## Pillar

```yaml
res-k8s:
  cert-manager: {}          # jetstack/cert-manager values
  trust-manager: {}         # trust-manager values
  rsc-cert-ca:
    name: rsc-cert-ca       # Bundle name. Required.
  issuers:
    selfsigned:
      name: selfsigned-issuer
      kind: ClusterIssuer
      spec:
        selfSigned: {}
    letsencrypt:
      name: letsencrypt-prod
      kind: ClusterIssuer
      spec:
        acme:
          server: https://acme-v02.api.letsencrypt.org/directory
```

`cyberrange-ca-issuer` is not read from this dict. It is created by the formula after the CA certificate exists. Other formulas (ingress, LDAP, Knative) point certificates at that name.
