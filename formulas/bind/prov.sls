include:
  - /formulas/bind/configure

{# DNSZone specs are the CRD spec. soaRecord needs adminEmail, expire,
   negativeTtl, primaryNs, refresh, retry, and serial; the apiserver rejects
   a partial SOA. clusterRef is the ClusterBind9Provider or Bind9Cluster
   name. The v0.8.3 CRD has no clusterProviderRef. recordsFrom is how this
   zone finds its records. #}
{% set dns = salt['pillar.get']('res-k8s:dns', {}) %}
{% set bindy_ns = dns.get('namespace', 'bindy-system') %}
{% set provider = dns.get('provider') or {} %}
{% set zones = dns.get('zones') or [] %}

{% for zone in zones %}
{% set zone_spec = zone.get('spec') or {} %}
{% if zone.get('name') and not zone_spec %}
bindy_zone_{{ zone['name'] }}:
  test.fail_without_changes:
    - name: {{ zone['name'] }}
    - comment: "res-k8s:dns:zones entry {{ zone['name'] }} is missing spec. DNSZone needs zoneName, recordsFrom, and a complete soaRecord."
{% elif zone.get('name') and zone_spec %}
bindy_zone_{{ zone['name'] }}:
  bindy.zone_present:
    - name: {{ zone['name'] }}
    - namespace: {{ bindy_ns }}
    - spec: {{ zone_spec | tojson }}
    - require:
      - cmd: wait_bindy_operator
{%- if provider.get('name') and provider.get('spec') %}
      - bindy: bindy_provider_{{ provider['name'] }}
{%- endif %}
{% endif %}
{% endfor %}
