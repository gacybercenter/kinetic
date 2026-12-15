# osh-fluentd Formula

Installs the OpenStack-Helm Fluentd chart in `openstack` and sets the Elasticsearch auth password from the Fluent Bit pillar. It does not create the OpenSearch user or the index roles. Those are in `formulas/common/k8s-efk`.

`install.sls` is empty. `init.sls` includes `configure.sls`.

## What it does

Installs release `fluentd` from chart `openstack-helm/fluentd` in namespace `openstack`. No chart version is pinned. Chart values are `osh_values:fluentd`, not `osh`. The values file is kept. Helm waits, with a 300s timeout and a 10s interval. `wait` is left at the default, true, so this one waits for the release. Nova and Neutron set `wait: false`.

One `--set` overrides the values dict:

```text
endpoints.elasticsearch.auth.admin.password = pillar opensearch_fluentbit_password
```

The chart key says `admin`. The value is the Fluent Bit user's password, the same one `formulas/common/k8s-efk` writes into Secret `opensearch-fluentbit-password`. The username is not injected. It stays in `osh_values:fluentd`.

This formula does not add the Helm repo and does not include `formulas/osh-helm-repos`. The `openstack-helm` repo has to already be present, or the release fails.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-fluent pillar='{"k8s": "<minion>"}'
```

That applies `formulas.osh-fluentbit`, then this formula. The state id is `deploy_osh_fluent`. The file comment says "fluent". Applying `formulas.osh-fluentd` alone does not install Fluent Bit.

## Pillar

```yaml
opensearch_fluentbit_password: ...   # required. --set fails the render if it is missing
osh_values:
  fluentd: {}                        # chart values; --set wins for the password
```
