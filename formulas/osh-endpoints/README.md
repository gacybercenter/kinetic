# osh-endpoints Formula

Creates the OpenStack namespace and labels nodes for the OpenStack-Helm charts. It does not create Keystone endpoints. Those are registered by each service chart (Cinder, Nova, Neutron, and the rest).

`install.sls` is empty. `init.sls` includes `configure.sls`.

## What it does

1. Ensures namespace `nginx_ingress_namespace`, default `openstack`. The comment still says NGINX. The current ingress is Traefik. The namespace name is the only thing this state takes from that pillar key.
2. For each key in `osh_labels`, sets that label to `enabled` on each listed node. A missing `osh_labels` is a no-op, not a failure.

`k8s.node_label_present` adds or updates. It does not remove a label that leaves the pillar. The `namespace` argument is unused. Node labels are cluster-scoped. The state still requires one, so the formula passes `unused-namespace`.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-endpoints pillar='{"k8s": "<minion>"}'
```

That applies `formulas.osh-endpoints` on the named minion. The state id in that file is `deploy_osh_helm_repos`. It does not add the Helm repo. That is `formulas/osh-helm-repos`.

Run this before the service charts. Their node selectors (see `formulas/nova/pillar.example`) expect these labels. The charts themselves do not apply them.

## Pillar

```yaml
nginx_ingress_namespace: openstack   # default
osh_labels:
  openstack-control-plane:
    - master-rsc-0
    - master-rsc-1
  openstack-compute-node:
    - compute-rsc-0
```

The label value is always `enabled`. The pillar only supplies the key and the node list.
