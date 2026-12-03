include:
  - /formulas/bind/install

{# Specs are the CRD spec, unchanged. allowQuery and allowTransfer have no
   operator defaults. role on an instance is required. The provider is
   cluster-scoped. v0.8.3 exposes DNS from primary.service.spec, not
   primary.service.type; that field is unknown and the apiserver drops it,
   so the operator would leave the Service as ClusterIP. #}
{% set dns = salt['pillar.get']('res-k8s:dns', {}) %}
{% set bindy_ns = dns.get('namespace', 'bindy-system') %}
{% set bindy_ip = (dns.get('ip') or '') | trim %}
{% set cluster = dns.get('cluster') or {} %}
{% set instance = dns.get('instance') or {} %}
{% set provider = dns.get('provider') or {} %}
{# Copy spec so the MetalLB merge does not mutate pillar. #}
{% set provider_spec = {} %}
{% if provider.get('spec') %}
{% do provider_spec.update(provider['spec']) %}
{% set provider_primary = {} %}
{% do provider_primary.update(provider['spec'].get('primary') or {}) %}
{% set provider_service = {} %}
{% do provider_service.update((provider['spec'].get('primary') or {}).get('service') or {}) %}
{% set provider_service_spec = {} %}
{% do provider_service_spec.update(provider_service.get('spec') or {}) %}
{# Honor a spec.type, then a misplaced service.type, else LoadBalancer. #}
{% set service_type = provider_service_spec.get('type') or provider_service.get('type') or 'LoadBalancer' %}
{% do provider_service_spec.update({'type': service_type}) %}
{# MetalLB refuses a Service that has both loadBalancerIPs and spec.loadBalancerIP.
   Pin with the annotation. If the spec already names an IP, leave that alone. #}
{% set provider_annotations = {
  'metallb.universe.tf/address-pool': 'bindy-dns',
} if bindy_ip else {} %}
{% if bindy_ip and service_type == 'LoadBalancer' and not provider_service_spec.get('loadBalancerIP') %}
{% do provider_annotations.update({
  'metallb.universe.tf/loadBalancerIPs': bindy_ip,
}) %}
{% endif %}
{% do provider_annotations.update(provider_service.get('annotations') or {}) %}
{% if 'type' in provider_service %}
{% do provider_service.pop('type') %}
{% endif %}
{% do provider_service.update({
  'annotations': provider_annotations,
  'spec': provider_service_spec,
}) %}
{% do provider_primary.update({'service': provider_service}) %}
{% do provider_spec.update({'primary': provider_primary}) %}
{% endif %}

{% if cluster.get('name') and cluster.get('spec') %}
bindy_cluster_{{ cluster['name'] }}:
  bindy.cluster_present:
    - name: {{ cluster['name'] }}
    - namespace: {{ bindy_ns }}
    - spec: {{ cluster['spec'] | tojson }}
    - require:
      - cmd: wait_bindy_operator
{% endif %}

{% if instance.get('name') and instance.get('spec') %}
bindy_instance_{{ instance['name'] }}:
  bindy.instance_present:
    - name: {{ instance['name'] }}
    - namespace: {{ bindy_ns }}
    - spec: {{ instance['spec'] | tojson }}
    - require:
      - cmd: wait_bindy_operator
{%- if cluster.get('name') and cluster.get('spec') %}
      - bindy: bindy_cluster_{{ cluster['name'] }}
{%- endif %}
{% endif %}

{# The MetalLB annotation pins res-k8s:dns:ip. That address still has to be
   in the bindy-dns pool, which install.sls creates. Do not also set
   spec.loadBalancerIP; MetalLB will not allocate if both are present.
   User annotations and an explicit service spec win. #}
{% if provider.get('name') and not provider.get('spec') %}
bindy_provider_{{ provider['name'] }}:
  test.fail_without_changes:
    - name: {{ provider['name'] }}
    - comment: "res-k8s:dns:provider.spec is missing. ClusterBind9Provider needs allowQuery and allowTransfer; they have no operator default."
{% elif provider.get('name') and provider.get('spec') %}
bindy_provider_{{ provider['name'] }}:
  bindy.provider_present:
    - name: {{ provider['name'] }}
    - spec: {{ provider_spec | tojson }}
    - require:
      - cmd: wait_bindy_operator
      - k8s: bindy_bindcar_tokenreview_binding
{%- if bindy_ip %}
      - k8s: ensure_bindy_metallb_advertisement
{%- endif %}
{% endif %}
