# heat Formula

Deploys OpenStack Heat with the OpenStack-Helm chart and publishes the Heat and CloudFormation APIs on the external Gateway. This is not `formulas/heat/old`. That path installs the apt packages and writes `/etc/heat/heat.conf`. It is unused.

Pillar is under `osh`. There is no `pillar.example` in this directory.

## What it does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`), which installs the `osh` Helm plugin and adds `openstack-helm`.
2. Creates two HTTPRoutes in `openstack`. Both attach to Gateway `traefik-external` in `ingress`, listener `websecure-ext`.
   - `heat-route` sends `/` to Service `heat-api` port 8004.
   - `cloudformation-route` sends `/` to Service `cfn-api` port 8000.
3. Installs release `heat` from chart `openstack-helm/heat` version `2026.1.1+def4ba558` in `openstack`. Chart values are `osh:heat:values`. The `--set` flags below override that dict for passwords. The values file is kept. Helm waits up to 300s.
4. Deletes completed Jobs in `openstack` after the release. Heat chart hooks leave those behind, and a later upgrade refuses to replace a Job whose spec is immutable.

`install.sls` is empty. `init.sls` includes `configure.sls`, and that is the whole formula.

TLS terminates on the Gateway listener. This formula does not create the certificate. The Gateway and listener have to exist before the routes are useful. Both routes are created before the Helm release.

The chart registers Heat in Keystone. This formula does not create service or endpoint objects itself.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-heat pillar='{"k8s": "<minion>"}'
```

That applies `formulas.heat` on the named minion. The state id inside the orchestration is `deploy_osh_keystone`. It still targets this formula. MariaDB, RabbitMQ, and Keystone are not installed here.

## Pillar

`osh:heat:heat_ingress:hosts` and `osh:heat:cloudformation_ingress:hosts` are both required. Each entry is a hostname string, or a dict with a `host` key. Both shapes are flattened to that route's `hostnames` list. A missing key fails the render before any state runs.

```yaml
osh:
  mariadb_admin: ...
  rabbitmq_admin: ...
  osh_users:
    admin: ...                 # Keystone admin password
  heat:
    heat_ingress:
      hosts:
        - heat.rsc.gacyberrange.org
    cloudformation_ingress:
      hosts:
        - cloudformation.rsc.gacyberrange.org
    users:
      heat_admin: ...          # db user heat, and Keystone user heat
      heat_rq_user: ...        # RabbitMQ user heat
      heat_trust: ...          # Keystone heat_trustee
      heat_domain: ...         # Keystone heat_stack_user
      heat_test: ...
    values:                    # chart values; --set wins over this dict
```

Usernames are fixed in the state, not read from pillar: MariaDB admin `root`, database user `heat`, RabbitMQ admin `rabbitmq`, RabbitMQ user `heat`. Only the passwords come from pillar. The Keystone admin, heat, trustee, stack-user, and test usernames are left to the chart values.
