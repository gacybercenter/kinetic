# horizon Formula

Deploys the OpenStack dashboard with the OpenStack-Helm chart and publishes it on the external Gateway. This is not `formulas/horizon/old`. That path installs the apt packages and writes `local_settings.py` and the Apache config. It is unused.

Pillar is under `osh`. There is no `pillar.example` in this directory.

## What it does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`), which installs the `osh` Helm plugin and adds `openstack-helm`. `install.sls` is that include. The chart has no host packages.
2. Creates HTTPRoute `horizon-route` in `openstack`. It attaches to Gateway `traefik-external` in `ingress`, listener `websecure-ext`, and sends `/` to Service `horizon-int` port 80.
3. Installs release `horizon` from chart `openstack-helm/horizon` in `openstack`. No chart version is pinned. Chart values are `osh:horizon:values`. The `--set` flags below override that dict. The values file is kept. Helm waits up to 300s.
4. Deletes completed Jobs in `openstack` after the release. Chart hooks leave those behind, and a later upgrade refuses to replace a Job whose spec is immutable.

`init.sls` includes `configure.sls`.

TLS terminates on the Gateway listener. This formula does not create the certificate. The Gateway and listener have to exist before the route is useful. The route is created before the Helm release.

The backend name is fixed as `horizon-int`. The chart names that Service from `endpoints.dashboard.hosts.default`. If the values use another name, the route points at a Service that does not exist.

Horizon has no RabbitMQ user and no Keystone service account. Database user, `SECRET_KEY` settings other than the one injected here, and SSO live in `osh:horizon:values`.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-horizon pillar='{"k8s": "<minion>"}'
```

That applies `formulas.horizon` on the named minion. MariaDB and Keystone are not installed here.

## Pillar

`osh:horizon:ingress:hosts` is required. Each entry is a hostname string, or a dict with a `host` key. Both shapes are flattened to the HTTPRoute `hostnames` list. A missing key fails the render before any state runs.

```yaml
osh:
  mariadb_admin: ...
  osh_users:
    admin: ...                 # Keystone admin password
  horizon:
    secret_key: ...            # local_settings horizon_secret_key
    ingress:
      hosts:
        - dashboard.rsc.gacyberrange.org
    values:                    # chart values; --set wins over this dict
      endpoints:
        dashboard:
          hosts:
            default: horizon-int
```

Usernames are fixed in the state, not read from pillar: MariaDB admin `root`. Only that password, the Keystone admin password, and `osh:horizon:secret_key` are injected. The dashboard database password stays in `osh:horizon:values` (`endpoints.oslo_db.auth.horizon`).
