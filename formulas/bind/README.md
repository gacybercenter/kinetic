# bind Formula

Deploys the [Bindy](https://bindy.firestoned.io/) DNS operator and publishes zones from pillar. This is not the `formulas/bind/old` BIND package install. That path is unused.

Pillar is `res-k8s:dns`. A worked example is `pillar.example`. Record field names and the `bindy` state module are documented in `docs/kinetic-bindy.md`.

## What it does

1. Downloads the Bindy release bundle and applies it. The pin is v0.8.3.
2. Adds the TokenReview binding the bundle omits, so the bindcar sidecar can validate the operator token.
3. Reserves one MetalLB address for the DNS Service.
4. Creates the cluster-scoped `ClusterBind9Provider` and pins that address with a MetalLB annotation.
5. `prov.sls` creates the `DNSZone` resources and the records those zones select.

`init.sls` includes `configure.sls` only. Zones and records are a separate apply.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-bindy pillar='{"k8s": "<minion>"}'
```

That runs `formulas.bind` on the named minion. It installs the operator and the provider. It does not create zones or records. Apply `formulas.bind.prov` after the provider exists:

```bash
salt '<minion>' state.apply formulas.bind.prov
```

MetalLB and a default StorageClass must already be on the cluster. The local-path provisioner in the Bindy guide is for Kind and is not installed here.

## Pillar

```yaml
res-k8s:
  dns:
    namespace: bindy-system          # default
    version: v0.8.3                  # default; release tag for the install bundle
    ip: 10.150.1.53                  # required for the MetalLB pool
    metallb_namespace: metallb-system
    provider:
      name: production-dns
      spec:                          # ClusterBind9Provider spec, passed through
        version: "9.18"
        primary:
          replicas: 1
        global:
          allowQuery:
            - 0.0.0.0/0
          allowTransfer:
            - 10.0.0.0/8
    zones:
      - name: rsc-gacyberrange-org   # Kubernetes object name
        spec:                        # DNSZone spec, passed through
          zoneName: rsc.gacyberrange.org
    records:
      - name: rsc-keystone           # Kubernetes object name
        kind: ARecord                # default. see kinds below
        labels:
          zone: rsc.gacyberrange.org
        spec:
          name: keystone             # name inside the zone, not the object name
          ipv4Addresses:
            - 10.150.1.247
```

`cluster` and `instance` are optional. Set `name` and `spec` under either to create a `Bind9Cluster` or a `Bind9Instance` instead of letting the provider own the instances. `instance` waits on `cluster` when both are set.

## Provider

`allowQuery` and `allowTransfer` have no operator default. A provider spec that omits them makes BIND refuse queries and transfers, so a provider without `spec` fails the state.

The operator exposes DNS from `primary.service.spec`, not `primary.service.type`. The v0.8.3 CRD drops that field and leaves the Service as ClusterIP. This formula copies a misplaced `service.type` into `service.spec.type`, and defaults the type to `LoadBalancer`.

`res-k8s:dns:ip` is pinned with `metallb.universe.tf/loadBalancerIPs` and `metallb.universe.tf/address-pool: bindy-dns`. Do not also set `spec.loadBalancerIP`. MetalLB will not allocate when both are present. An explicit `loadBalancerIP` in the pillar spec is left alone, and pillar annotations win over the ones this formula adds. A missing `ip` fails the pool state instead of advertising an empty range.

## Zones

`zones[].spec` is the CRD spec. The apiserver rejects a partial SOA, so `soaRecord` needs `adminEmail`, `expire`, `negativeTtl`, `primaryNs`, `refresh`, `retry`, and `serial`.

`clusterRef` is the provider name. v0.8.3 has no `clusterProviderRef`. `clusterRef` also does not select instances. Without `bind9InstancesFrom`, the zone never tags records and they stay `NotSelected`. The selector has to match the labels the operator puts on the `Bind9Instance`:

```yaml
bind9InstancesFrom:
  - selector:
      matchLabels:
        bindy.firestoned.io/cluster: production-dns
        bindy.firestoned.io/role: primary
```

A zone does not list its records. `recordsFrom` selects them. A record whose labels do not match is created and never published.

## Records

`kind` defaults to `ARecord`. The other accepted kinds are `AAAARecord`, `CNAMERecord`, `MXRecord`, `TXTRecord`, `NSRecord`, `SRVRecord`, `CAARecord`, and `PTRRecord`. Anything else fails the state.

`labels` and `spec` are both required. `labels.zone` has to equal the zone selector. `spec` is the CRD spec: `name` is the name inside the zone (`@` is the apex), and address fields are lists (`ipv4Addresses`, not `ipv4Address`). Targets the Bindy guide calls FQDNs must end with a dot, or BIND treats them as relative to the zone.

Record states run after every zone in the pillar. Field-level arguments for the `bindy.*_record_present` states are in `docs/kinetic-bindy.md`.
