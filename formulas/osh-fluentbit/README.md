# osh-fluentbit Formula

Installs the OpenStack-Helm Fluent Bit chart in `openstack`. It does not create the OpenSearch user, the index roles, or the per-service ConfigMaps. Those are in `formulas/common/k8s-efk` and the service formulas (LDAP, Keycloak).

`install.sls` is empty. `init.sls` includes `configure.sls`.

## What it does

Installs release `fluentbit` from chart `openstack-helm/fluentbit` in namespace `openstack`. No chart version is pinned. Chart values are `osh_values:fluentbit`, not `osh`. The values file is kept. Helm waits, with a 600s timeout and a 10s interval. The default `wait` is true, so this one does wait for the release. Nova and Neutron set `wait: false`.

This formula does not add the Helm repo and does not include `formulas/osh-helm-repos`. The `openstack-helm` repo has to already be present, or the release fails.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-fluent pillar='{"k8s": "<minion>"}'
```

That applies this formula, then `formulas.osh-fluentd`. Fluentd waits on Fluent Bit. The file comment says "fluent". The first state id is `deploy_osh_fluentbit`.

## Pillar

```yaml
osh_values:
  fluentbit: {}    # passed through as the chart values file
```

An empty dict installs the chart defaults. Filters, outputs, and the OpenSearch credentials belong in that dict. This formula does not inject them.
