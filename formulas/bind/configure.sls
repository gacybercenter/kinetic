include:
  - /formulas/bind/install

{# Bind9Cluster and Bind9Instance specs are the CRD spec, unchanged.
   allowQuery and allowTransfer have no operator defaults. Omit them and
   BIND refuses queries and transfers. role on an instance is required.
   Volumes, if set, use the cluster StorageClass. #}
{% set dns = salt['pillar.get']('res-k8s:dns', {}) %}
{% set bindy_ns = dns.get('namespace', 'bindy-system') %}
{% set bindy_ip = (dns.get('ip') or '') | trim %}
{% set cluster = dns.get('cluster') or {} %}
{% set instance = dns.get('instance') or {} %}
{% set provider = dns.get('provider') or {} %}
{# Copy spec so the MetalLB annotation merge does not mutate pillar. #}
{% set provider_spec = {} %}
{% if provider.get('spec') %}
{% do provider_spec.update(provider['spec']) %}
{% set provider_primary = {} %}
{% do provider_primary.update(provider['spec'].get('primary') or {}) %}
{% set provider_service = {} %}
{% do provider_service.update((provider['spec'].get('primary') or {}).get('service') or {}) %}
{% set provider_annotations = {
  'metallb.universe.tf/address-pool': 'bindy-dns',
  'metallb.universe.tf/loadBalancerIPs': bindy_ip,
} if bindy_ip else {} %}
{% do provider_annotations.update(provider_service.get('annotations') or {}) %}
{% do provider_service.update({
  'type': provider_service.get('type') or 'LoadBalancer',
  'annotations': provider_annotations,
}) %}
{% do provider_primary.update({'service': provider_service}) %}
{% do provider_spec.update({'primary': provider_primary}) %}
{% endif %}

{% if cluster.get('name') and cluster.get('spec') %}
{% set cluster_doc = {
  'apiVersion': 'bindy.firestoned.io/v1beta1',
  'kind': 'Bind9Cluster',
  'metadata': {'name': cluster['name'], 'namespace': bindy_ns},
  'spec': cluster['spec'],
} %}
bindy_cluster_manifest:
  file.managed:
    - name: /var/cache/kinetic/bindy-cluster.json
    - contents: {{ cluster_doc | tojson }}
    - mode: 644
    - makedirs: True

bindy_cluster_{{ cluster['name'] }}:
  cmd.run:
    - name: kubectl apply -f /var/cache/kinetic/bindy-cluster.json
    - require:
      - cmd: wait_bindy_operator
      - file: bindy_cluster_manifest
{% endif %}

{% if instance.get('name') and instance.get('spec') %}
{% set instance_doc = {
  'apiVersion': 'bindy.firestoned.io/v1beta1',
  'kind': 'Bind9Instance',
  'metadata': {'name': instance['name'], 'namespace': bindy_ns},
  'spec': instance['spec'],
} %}
bindy_instance_manifest:
  file.managed:
    - name: /var/cache/kinetic/bindy-instance.json
    - contents: {{ instance_doc | tojson }}
    - mode: 644
    - makedirs: True

bindy_instance_{{ instance['name'] }}:
  cmd.run:
    - name: kubectl apply -f /var/cache/kinetic/bindy-instance.json
    - require:
      - cmd: wait_bindy_operator
      - file: bindy_instance_manifest
{%- if cluster.get('name') %}
      - cmd: bindy_cluster_{{ cluster['name'] }}
{%- endif %}
{% endif %}

{# Cluster-scoped. primary.service is the LoadBalancer the operator creates.
   loadBalancerIPs pins res-k8s:dns:ip. That address still has to be in the
   bindy-dns MetalLB pool, which install.sls creates. User annotations win. #}
{% if provider.get('name') and not provider.get('spec') %}
bindy_provider_{{ provider['name'] }}:
  test.fail_without_changes:
    - name: {{ provider['name'] }}
    - comment: "res-k8s:dns:provider.spec is missing. ClusterBind9Provider needs allowQuery and allowTransfer; they have no operator default."
{% elif provider.get('name') and provider.get('spec') %}
{% set provider_doc = {
  'apiVersion': 'bindy.firestoned.io/v1beta1',
  'kind': 'ClusterBind9Provider',
  'metadata': {'name': provider['name']},
  'spec': provider_spec,
} %}
bindy_provider_manifest:
  file.managed:
    - name: /var/cache/kinetic/bindy-provider.json
    - contents: {{ provider_doc | tojson }}
    - mode: 644
    - makedirs: True

bindy_provider_{{ provider['name'] }}:
  cmd.run:
    - name: kubectl apply -f /var/cache/kinetic/bindy-provider.json
    - require:
      - cmd: wait_bindy_operator
      - file: bindy_provider_manifest
{%- if bindy_ip %}
      - k8s: ensure_bindy_metallb_advertisement
{%- endif %}
{% endif %}
