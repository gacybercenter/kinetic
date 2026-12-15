# keystone Formula

Deploys OpenStack Keystone with the OpenStack-Helm chart, publishes it on the external Gateway, and wires Keycloak in as an OpenID Connect provider. LDAP, Keycloak, and the role-assignment rules are documented in `docs/ldap-keycloak-keystone.md`. There is no `pillar.example` in this directory.

`install.sls` is a comment. The LDAP CA is mounted from the trust-manager Bundle ConfigMap, not a Secret this formula creates.

## What configure does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`).
2. Registers a confidential Keycloak client in realm `osh:keystone_oidc:realm` (default `rsc`). `direct_access_grants` is off. Redirect URI and client secret are required pillar. Default scopes are optional.
3. Creates HTTPRoute `keystone-route` in `openstack`. It attaches to Gateway `traefik-external` in `ingress`, listener `websecure-ext`, and sends `/` to Service `keystone-api` port 5000.
4. Writes ConfigMap `keystone-federation-conf`. Auth methods are `password,token,openid`. `trusted_dashboard` is the first Horizon host plus `http://localhost:9990/auth/websso/`. Token expiration is `osh:keystone_oidc:token_expiration`, default 1800.
5. Writes ConfigMap `keystone-application-credential-conf`. Driver `ttl_sql`, user limit 10, default TTL 30 days, max 90, never-expire off.
6. Renders `files/keystone-wsgi-values.yaml.j2` to `/tmp/keystone-wsgi-values.yaml` and passes it as a Helm values file. `--set` cannot carry the multi-line Apache config. The file is mode 0600 and is deleted after Helm consumes it. It contains the OIDC client secret and crypto passphrase.
7. Installs release `keystone` from chart `openstack-helm/keystone` in `openstack`. No chart version is pinned. Chart values are the whole `osh:keystone` dict. The values file is kept. Helm waits up to 300s.

TLS terminates on the Gateway listener. This formula does not create the certificate.

`osh:keystone_ingress:hosts` must be a list of dicts with a `host` key. A bare hostname string fails the render. Cinder and Heat accept both shapes. This one does not.

The wsgi template hardcodes `ServerName keystone.rsc.gacyberrange.org` and the Keycloak protocol paths. The Keycloak client redirect URI has to match those locations.

## Federation

`init.sls` includes `federation.sls`, so a chart deploy also registers the identity provider and the projects. `federation.sls` includes `configure.sls`, so applying only `formulas.keystone.federation` still runs the Helm release.

Nothing in this file runs until `kinetic_openstack.health_check` can get a token. Helm ready is not enough. Timeout 180s, interval 5s, cloud name `osh:keystone_oidc:cloud` (default `rsc`).

Then, in order:

1. Identity provider `keycloak` (overrides: `idp_name`) on domain `realm`. The domain must already exist. This state does not create it. `remote_ids` is `remote_id`, or the discovery URL with `/.well-known` and everything after it stripped.
2. Mapping `keycloak_openid`. The default rule maps `OIDC-preferred_username` onto an existing user of that name in the realm domain (`type: local`). It does not create a shadow user. Replace the rules with `mapping_rules` if that match is wrong.
3. Protocol `openid` on that identity provider, using that mapping.
4. One project per unique name gathered from `ldap:groups[]:openstack:projects`. A group entry may be one mapping or a list. The project name defaults to the group `cn`. The description defaults to `Project for <name>`. The domain defaults to `Default`. Roles default to `[member]`. Assignments are on the LDAP group, in the realm domain, not on a user this formula creates.

Two groups that name the same project become one project state. Emitting one state per group would collide on the state id.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-keystone pillar='{"k8s": "<minion>"}'
```

That applies `formulas.keystone`, including federation. The comment at the top of that file says MariaDB. The state id is `deploy_osh_keystone`.

```bash
salt-run state.orchestrate orch.k8s-auth-sync pillar='{"k8s": "<minion>"}'
```

That applies LDAP provisioning, then `formulas.keystone.federation`. Use it after `ldap:groups` changes. It re-runs the chart because federation includes configure.

MariaDB, RabbitMQ, Keystone's LDAP domain, and Keycloak are not installed here.

## Pillar

```yaml
osh:
  mariadb_admin: ...
  rabbitmq_admin: ...
  keystone_admin: ...          # db user keystone
  keystone-rq-user: ...        # RabbitMQ user keystone. Hyphen, not an underscore.
  keystone_ingress:
    hosts:
      - host: keystone.rsc.gacyberrange.org
  keystone: {}                 # chart values; --set and the wsgi file win
  keystone_oidc:
    realm: rsc
    client_id: keystone
    client_secret: ...
    redirect_uri: https://keystone.rsc.gacyberrange.org/v3/OS-FEDERATION/identity_providers/keycloak/protocols/openid/auth
    provider_metadata_url: https://keycloak.example/realms/rsc/.well-known/openid-configuration
    crypto_passphrase: ...
    token_expiration: 1800
    default_client_scopes: []
  horizon:
    ingress:
      hosts:
        - host: dashboard.rsc.gacyberrange.org
  osh_users:
    admin: ...
    test: ...
ldap:
  admin-user:
    password: ...              # domain-specific LDAP driver, conf.ks_domains.rsc.ldap.password
  groups:
    - cn: admins
      openstack:
        projects:
          - name: se_cyber
            roles: [admin]
res-k8s:
  rsc-cert-ca:
    name: rsc-cert-ca          # ConfigMap mounted as the LDAP CA
  keycloak:
    connection: {}             # defaults: k8s://keycloak/keycloak-service:8443, secret keycloak-admin
```

Usernames fixed in the state: MariaDB admin `root`, database user `keystone`, RabbitMQ admin `rabbitmq`, RabbitMQ user `keystone`. Keystone admin and test passwords come from `osh:osh_users`. The admin username is left to the chart values.
