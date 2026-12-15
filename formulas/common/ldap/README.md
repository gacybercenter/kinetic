# ldap Formula

Installs the OpenLDAP-HA chart and creates the directory root and organizational units. It does not create users or groups. `configure.sls` stops at the OU loop. The comment below that says admin users and groups are created here. They are not. `formulas/common/ldapadmin` provisions users, groups, and the ACLs. Keystone projects for those groups are `formulas/keystone/federation.sls`.

`init.sls` includes `configure.sls`. `configure.sls` includes `install.sls`.

## Install

1. Includes the Helm binary install, then a `test.nop` that requires that SLS.
2. Adds repo `helm-openldap` at `https://jp-gouin.github.io/helm-openldap/` and runs `helm repo update`.
3. Creates namespace `ldap:namespace`.
4. Creates a dockerconfigjson pull secret. Name, registry, user, and key come from `ldap:pull_secret`. User defaults to `build-token`.
5. Creates a cert-manager Certificate from `ldap:cert`, not from `res-k8s:certs`. Fields are `name`, `namespace`, `secret_name`, `issuer`, `issuer_kind`, `commonname`, `dns_names`, and `ip_addresses`. Duration 2160h, renew 360h before expiry. The certificate namespace does not require the LDAP namespace state. If they differ, the require does not create the certificate namespace.
6. Writes the chart's existing Secret (`ldap:values:global:existingSecret`) with `LDAP_ADMIN_PASSWORD` and `LDAP_CONFIG_ADMIN_PASSWORD`, both set to `ldap:admin-user:password`.
7. If `opensearch_fluentbit_username` is set, writes Secret `fluentbit-creds` with that user and `opensearch_fluentbit_password`.
8. If `ldap:logger-cm` is set, writes that ConfigMap. It requires the Fluent Bit secret. A logger ConfigMap without the username pillar fails because that state id does not exist.
9. Installs release `openldap-ha` from `helm-openldap/openldap-stack-ha` at `ldap:version`. Values are `ldap:values`. The values file is kept. Helm waits, 300s. The release requires the certificate and the repo. It does not require the admin secret. The chart will not start if `existingSecret` is missing and the secret state has not finished.

## Configure

Writes `/tmp/ca.pem` from `ldap:cert:ca` and registers connection spec `ldap_config_connection`. The URL is `ldap://` plus `ldap:cert:commonname`. Bind DN is `cn=<admin-user.name>,dc=rsc,dc=gacyberrange,dc=org`. That suffix is hardcoded. A root DN that is not under `dc=rsc,dc=gacyberrange,dc=org` will not match the bind DN. StartTLS is on. The client secret name is hardcoded `ldap-client-tls`. The certificate state writes `ldap:cert:secret_name`. Those two names have to be the same secret, or StartTLS reads a secret this formula did not create.

Then `ldap.root_dn_present` from `ldap:root_dn` (`dn`, `o`), and one `ldap.ou_present` per `ldap:orgunits[]` entry (`name`). Users and groups are not in this file.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-authldap pillar='{"k8s": "<minion>"}'
```

That applies `formulas.common.ldap`. The comment in that file says authentication and storage. `orch.k8s-auth` applies the same formula after Keycloak, and that step waits on the CNPG operator, not on Keycloak.

Directory contents after the OUs are a separate apply:

```bash
salt '<minion>' state.apply formulas.common.ldapadmin.prov
```

## Pillar

```yaml
ldap:
  namespace: ldap
  version: 4.3.0
  pull_secret:
    name: ldap-repo-secret
    repo: registry.example
    user: build-token
    key: ...
  cert:
    name: ldap-tls
    namespace: ldap
    secret_name: ldap-client-tls
    issuer: cyberrange-ca-issuer
    issuer_kind: ClusterIssuer
    commonname: ldap.rsc.gacyberrange.org
    dns_names:
      - ldap.rsc.gacyberrange.org
    ip_addresses: []
    ca: |
      -----BEGIN CERTIFICATE-----
      ...
  admin-user:
    name: admin
    password: ...
  root_dn:
    dn: dc=rsc,dc=gacyberrange,dc=org
    o: RSC
  orgunits:
    - name: users
    - name: groups
  values:
    global:
      existingSecret: ldap-admin
  logger-cm: {}                 # optional. requires opensearch_fluentbit_username
opensearch_fluentbit_username: fluentbit
opensearch_fluentbit_password: ...
```
