{# Bindy DNS operator. Install is the release bundle, which includes the
   CRDs, RBAC, and the bindcar TokenReview pieces. Storage is left to the
   cluster StorageClass; the local-path provisioner in the guide is only
   for Kind. res-k8s:dns:version moves off the pin. #}
{% set bindy = pillar.get('res-k8s:dns', {}) %}
{% set bindy_ns = bindy.get('namespace', 'bindy-system') %}
{% set bindy_version = bindy.get('version', 'v0.8.3') %}
{% set bindy_manifest = '/var/cache/kinetic/bindy-' ~ bindy_version ~ '-install.yaml' %}

ensure_bindy_namespace:
  k8s.namespace_present:
    - namespace: {{ bindy_ns }}

bindy_install_manifest:
  file.managed:
    - name: {{ bindy_manifest }}
    - source: https://github.com/firestoned/bindy/releases/download/{{ bindy_version }}/install.yaml
    - skip_verify: True
    - makedirs: True
    - mode: 644

install_bindy:
  cmd.run:
    - name: kubectl apply -f {{ bindy_manifest }}
    - require:
      - k8s: ensure_bindy_namespace
      - file: bindy_install_manifest

wait_bindy_operator:
  cmd.run:
    - name: kubectl wait --for=condition=available --timeout=300s deployment/bind9-operator -n {{ bindy_ns }}
    - require:
      - cmd: install_bindy
