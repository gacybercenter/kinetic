{# Bindy DNS operator. Install is the release bundle: CRDs, operator RBAC,
   and the bindcar token volume. The v0.8.3 bundle does not include the
   TokenReview Role. bindcar validates the operator token as the operand
   bind9 ServiceAccount, and without create tokenreviews that call is 401.
   Storage is left to the cluster StorageClass; the local-path provisioner
   in the guide is only for Kind. res-k8s:dns:version moves off the pin. #}
{% set bindy = salt['pillar.get']('res-k8s:dns', {}) %}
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
    - name: kubectl wait --for=condition=available --timeout=300s deployment/bindy -n {{ bindy_ns }}
    - require:
      - cmd: install_bindy

{# The sidecar runs as the bind9 ServiceAccount the operator creates with the
   instance. The binding may exist before that account does. A Bind9Instance
   in another namespace needs its own subject. #}
bindy_bindcar_tokenreview_role:
  k8s.clusterrole_present:
    - name: bindcar-tokenreview
    - rules:
      - api_groups:
        - authentication.k8s.io
        resources:
        - tokenreviews
        verbs:
        - create
    - require:
      - cmd: install_bindy

bindy_bindcar_tokenreview_binding:
  k8s.clusterrolebinding_present:
    - name: bindcar-tokenreview
    - cluster_role: bindcar-tokenreview
    - service_accounts:
      - {{ bindy_ns }}:bind9
    - require:
      - k8s: bindy_bindcar_tokenreview_role

{# One address, advertised on L2 the same way as the ingress pools.
   MetalLB wants a range even for a single IP. #}
{% set bindy_ip = (bindy.get('ip') or '') | trim %}
{% set metallb_ns = bindy.get('metallb_namespace', 'metallb-system') %}
{% if not bindy_ip %}
ensure_bindy_metallb_pool:
  test.fail_without_changes:
    - name: bindy-dns
    - comment: "res-k8s:dns:ip is missing. MetalLB needs that address for the bindy pool."
{% else %}
ensure_bindy_metallb_pool:
  k8s.metallb_pool_present:
    - namespace: unused-namespace
    - pool_name: bindy-dns
    - addresses:
      - {{ bindy_ip }}-{{ bindy_ip }}
    - metallb_namespace: {{ metallb_ns }}

ensure_bindy_metallb_advertisement:
  k8s.metallb_l2_advertisement_present:
    - namespace: unused-namespace
    - advertisement_name: bindy-dns-l2
    - pool_names:
      - bindy-dns
    - metallb_namespace: {{ metallb_ns }}
    - require:
      - k8s: ensure_bindy_metallb_pool
{% endif %}
