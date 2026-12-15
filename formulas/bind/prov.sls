include:
  - /formulas/bind/configure

{# DNSZone specs are the CRD spec. soaRecord needs adminEmail, expire,
   negativeTtl, primaryNs, refresh, retry, and serial; the apiserver rejects
   a partial SOA. clusterRef is the ClusterBind9Provider or Bind9Cluster
   name. The v0.8.3 CRD has no clusterProviderRef. bind9InstancesFrom is
   what selects the Bind9Instance resources; clusterRef does not. recordsFrom
   is how this zone finds its records. #}
{% set dns = salt['pillar.get']('res-k8s:dns', {}) %}
{% set bindy_ns = dns.get('namespace', 'bindy-system') %}
{% set provider = dns.get('provider') or {} %}
{% set zones = dns.get('zones') or [] %}
{% set records = dns.get('records') or [] %}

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

{# ARecord and the other record kinds. labels have to match the zone's
   recordsFrom selector or the zone never publishes them. spec is the CRD
   spec: name is the name inside the zone, ipv4Addresses is the RRset. #}
{% for record in records %}
{% set kind = record.get('kind') or 'ARecord' %}
{% set state = {
  'ARecord': 'a_record_present',
  'AAAARecord': 'aaaa_record_present',
  'CNAMERecord': 'cname_record_present',
  'MXRecord': 'mx_record_present',
  'TXTRecord': 'txt_record_present',
  'NSRecord': 'ns_record_present',
  'SRVRecord': 'srv_record_present',
  'CAARecord': 'caa_record_present',
  'PTRRecord': 'ptr_record_present',
}.get(kind) %}
{% set record_spec = record.get('spec') or {} %}
{% set record_labels = record.get('labels') or {} %}
{% if record.get('name') and not state %}
bindy_record_{{ record['name'] }}:
  test.fail_without_changes:
    - name: {{ record['name'] }}
    - comment: "res-k8s:dns:records entry {{ record['name'] }} has kind {{ kind }}, which is not a Bindy record."
{% elif record.get('name') and (not record_spec or not record_labels) %}
bindy_record_{{ record['name'] }}:
  test.fail_without_changes:
    - name: {{ record['name'] }}
    - comment: "res-k8s:dns:records entry {{ record['name'] }} needs spec and labels. The zone selector only sees matching labels."
{% elif record.get('name') %}
bindy_record_{{ record['name'] }}:
  bindy.{{ state }}:
    - name: {{ record['name'] }}
    - namespace: {{ bindy_ns }}
    - labels: {{ record_labels | tojson }}
    - spec: {{ record_spec | tojson }}
    - require:
{%- for zone in zones if zone.get('name') and zone.get('spec') %}
      - bindy: bindy_zone_{{ zone['name'] }}
{%- else %}
      - cmd: wait_bindy_operator
{%- endfor %}
{% endif %}
{% endfor %}
