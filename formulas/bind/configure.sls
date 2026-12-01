include:
  - /formulas/bind/install

{# Bind9Cluster and Bind9Instance specs are the CRD spec, unchanged.
   allowQuery and allowTransfer have no operator defaults. Omit them and
   BIND refuses queries and transfers. role on an instance is required.
   Volumes, if set, use the cluster StorageClass. #}
{% set dns = salt['pillar.get']('res-k8s:dns', {}) %}
{% set bindy_ns = dns.get('namespace', 'bindy-system') %}
{% set cluster = dns.get('cluster') or {} %}
{% set instance = dns.get('instance') or {} %}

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
