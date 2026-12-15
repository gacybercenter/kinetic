# cinder Formula

Deploys OpenStack Cinder with the OpenStack-Helm chart and publishes the API on the external Gateway. This is not `formulas/cinder/old`. That path installs the apt packages and writes `/etc/cinder/cinder.conf`. It is unused.

Pillar is under `osh`. There is no `pillar.example` in this directory.

## What it does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`), which installs the `osh` Helm plugin and adds `openstack-helm`.
2. Creates an HTTPRoute named `cinder-route` in `openstack`. It attaches to Gateway `traefik-external` in `ingress`, listener `websecure-ext`, and sends `/` to Service `cinder-api` port 8776.
3. Installs release `cinder` from chart `openstack-helm/cinder` in `openstack`. Chart values are `osh:cinder:values`. The `--set` flags below override that dict for passwords and the RBD secret UUID. The values file is kept. Helm waits up to 300s.

`install.sls` is empty. `init.sls` includes `configure.sls`, and that is the whole formula.

TLS terminates on the Gateway listener. This formula does not create the certificate. The Gateway and listener have to exist before the route is useful. The route is created before the Helm release, so the chart upgrade can probe the public URL.

The chart registers Cinder in Keystone. This formula does not create service or endpoint objects itself.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-cinder pillar='{"k8s": "<minion>"}'
```

That applies `formulas.cinder` on the named minion. MariaDB, RabbitMQ, Keystone, Glance, and the Ceph secret it references are not installed here.

## Pillar

`osh:cinder:cinder_ingress:hosts` is required. Each entry is a hostname string, or a dict with a `host` key. Both shapes are flattened to the HTTPRoute `hostnames` list.

```yaml
osh:
  mariadb_admin: ...
  rabbitmq_admin: ...
  libvirt_ceph_secret: ...          # UUID shared by both RBD backends
  osh_users:
    admin: ...                      # Keystone admin password
  glance:
    values:
      glance_admin: ...             # Keystone glance password, also used by Glance
  cinder:
    cinder_ingress:
      hosts:
        - cinder.rsc.gacyberrange.org
    users:
      cinder: ...                   # db, rabbitmq, and Keystone user cinder
      cinder_nova: ...
      cinder_swift: ...
      cinder_service_user: ...
      cinder-test: ...
    values:                         # chart values; --set wins over this dict
      # conf.backends.rbd1 and conf.backends.encrypted live here
```

Usernames are fixed in the state, not read from pillar: MariaDB admin `root`, database user `cinder`, RabbitMQ admin `rabbitmq`, RabbitMQ user `cinder`. Only the passwords come from pillar. The Keystone admin, glance, nova, swift, service, and test usernames are left to the chart values.

`osh:libvirt_ceph_secret` is set on both `conf.backends.rbd1.rbd_secret_uuid` and `conf.backends.encrypted.rbd_secret_uuid`. Define those backends in `osh:cinder:values`. This formula only injects the UUID.
