# k8s-efk Formula

Installs the OpenSearch operator and an OpenSearch cluster, then publishes the API and the dashboard on the internal Gateway. The name is leftover. This is not Elasticsearch, Fluentd, or Kibana, and it does not install Fluent Bit. That chart is `formulas/osh-fluentbit`.

`init.sls` includes `configure.sls`. `configure.sls` includes `install.sls`. `install.sls` includes `yaml-secrets.sls`.

## What it does

1. Creates namespace `efk_namespace`. This key is required. Later states default it to `efk` if it is missing, but the namespace state does not.
2. Adds repo `opensearch-operator` at `https://opensearch-project.github.io/opensearch-k8s-operator/` and refreshes the cache.
3. Installs release `opensearch-operator` from chart `opensearch-operator/opensearch-operator` in that namespace. Version is `opensearch_operator_version` when set. Values are `res-k8s:efk:operator:helm_values`. The values file is kept. Helm waits, timeout `opensearch_operator_wait_timeout` (default 300s), interval 15s.
4. Writes Secret `opensearch-security-config` from `yaml-secrets.sls`. Auth is HTTP basic against the internal user database, plus Keycloak OIDC. The discovery URL, subject key, and roles key are hardcoded: `https://keycloak.rsc.gacyberrange.org/realms/rsc/.well-known/openid-configuration`, `preferred_username`, `groups`.
5. Creates Certificate `opensearch-tls-secret` from ClusterIssuer `cyberrange-ca-issuer`. SANs include the service host, the headless service, and the two logger hostnames below. Duration 2160h.
6. Creates a client certificate `opensearch-admin` in Secret `opensearch-admin-tls`, for `securityadmin.sh`. RSA 2048, PKCS8, usage `client auth`. Duration 8760h.
7. Creates OpenSearch cluster `opensearch` from `res-k8s:efk:cluster:spec`. The CR waits on the security secret and the TLS certificate. It does not wait on the operator release. Including that SLS does not order the states.
8. HTTPRoute `opensearch-api-route` on Gateway `traefik-internal`, listener `websecure`, host `api.logger.services.gacyberrange.org`, backend Service `opensearch` port 9200.
9. HTTPRoute `opensearch-dashboard-route` on the same listener, host `dashboard.logger.services.gacyberrange.org`, backend Service `opensearch-dashboards` port 5601.
10. BackendTLSPolicy `efk-backend-tls` for Service `opensearch`, CA from Secret `opensearch-tls-secret`. The policy namespace is hardcoded `efk`, not `efk_namespace`.
11. Creates Secret `opensearch-fluentbit-password` and OpenSearchUser `fluentbit` on cluster `opensearch`. Password is `opensearch_fluentbit_password`.
12. Creates roles and binds them. Role object names are DNS-1123. Underscores are rejected.

| role | index | bound to |
| --- | --- | --- |
| `log-ldap-writer` | `openldap-audit-logs-` | user `fluentbit` |
| `audit-logs` | `openldap-audit-logs-*` | user `opensearch_user_name`, default `fluentbit` |
| `log-kc-writer` | `keycloak-logs-*` | same user |
| `audit-reader` | both index patterns, read | backend roles `se_cyber`, `ro` |
| `audit-admin` | both, plus `.opendistro-alerting-config`, read and write | backend role `admins` |

The comment in `configure.sls` says not to replace `dashboard_reader` or `all_access`. Those roles are not created here.

13. Creates alerting monitor `keycloak-index-freshness`. Query and schedule are hardcoded in the state module. Enabled, destination, and actions come from `opensearch_alerting:freshness_monitor`. Admin password is read from Secret `opensearch-admin-password` at render time, falling back to `opensearch_admin_password`. A first apply before that secret exists uses the fallback, or an empty password if both are missing.

TLS terminates on the Gateway listener. This formula does not create that certificate. `cyberrange-ca-issuer` comes from `formulas/common/k8s-certmanager`.

The two route hostnames are hardcoded. Changing `opensearch_service_host` does not change the public names, and the certificate always includes the hardcoded names as SANs.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-efk pillar='{"k8s": "<minion>"}'
```

That applies `formulas.common.k8s-efk` on the named minion. The state id is `deploy_elk`.

## Pillar

```yaml
efk_namespace: efk
opensearch_operator_version: ...          # optional chart pin
opensearch_operator_wait_timeout: 300
opensearch_service_host: opensearch
opensearch_fluentbit_password: ...        # required
opensearch_user_name: fluentbit           # default
opensearch_admin_password: ...            # fallback if the secret is empty
opensearch_alerting:
  freshness_monitor: {}
res-k8s:
  efk:
    operator:
      helm_values: {}
    cluster:
      spec: {}                            # required. OpenSearch CR spec
```

`readme.md` in this directory is stale. It documents an Elastic Helm install and a Fluent Bit chart. The states install the OpenSearch operator and a cluster CR.
