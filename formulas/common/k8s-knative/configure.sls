include:
  - /formulas/common/k8s-knative/install

{# Run:ai standard inference config, pointed at the Traefik Gateway this
   cluster already has. Does not install a Gateway, Kourier, or HAProxy.

   The Gateway must allow routes from knative-serving and from every
   project namespace that will run a Knative Service (traefik-internal
   allows All). HTTPRoute backendRefs stay in the Service namespace, so
   no ReferenceGrant is required for backends.

   class must be the GatewayClass name (traefik), not the Gateway name.
   service is the Service net-gateway-api probes and whose address it
   publishes. That is the internal Gateway's Service, not the Helm release
   traefik-external. Traefik is not in the extension's tested-ingress list.
   supported-features is left empty.

   The release YAML resets config-gateway to the Istio example. This patch
   runs after every apply. kubectl patch merge only sets the keys below, so
   the documented _example block is left alone.

   External access is Run:ai's default. Wildcard DNS for the inference
   domain must resolve to this Gateway's address. TLS is the listener's
   existing cert. Set issuer only when that cert does not cover domain;
   that mints runai-cluster-inference-tls-secret and appends it. Cluster-local
   skips both.

     res-k8s:knative:version: knative-v1.21.3
     res-k8s:knative:net_gateway_api_version: knative-v1.21.1
     res-k8s:knative:access: external
     res-k8s:knative:domain: runai.int.rsc.gacyberrange.org
     res-k8s:knative:gateway:
       class: traefik
       name: traefik-internal
       namespace: ingress
       service: traefik-internal
       section: websecure
#}
{% set knative = salt['pillar.get']('res-k8s:knative', {}) %}
{% set knative_ns = knative.get('namespace', 'knative-serving') %}
{% set gateway = knative.get('gateway') or {} %}
{% set gw_class = gateway.get('class', 'traefik') %}
{% set gw_name = gateway.get('name', 'traefik-internal') %}
{% set gw_ns = gateway.get('namespace', 'ingress') %}
{% set gw_svc = gateway.get('service', 'traefik-internal') %}
{% set gw_section = gateway.get('section', 'websecure') %}
{% set domain = (knative.get('domain') or '') | trim %}
{% set access = (knative.get('access') or 'external') | trim | lower %}
{% set external = access != 'cluster-local' %}
{% set scheme = (knative.get('external_scheme') or ('https' if external else 'http')) | trim %}
{% set tls_secret = knative.get('tls_secret', 'runai-cluster-inference-tls-secret') %}
{% set issuer = (knative.get('issuer') or '') | trim %}
{% set issuer_kind = knative.get('issuer_kind', 'ClusterIssuer') %}
{% set queue_image = (knative.get('queue_sidecar_image') or '') | trim %}
{% set metrics_endpoint = (knative.get('metrics_endpoint') or 'http://prometheus-operated.runai.svc.cluster.local:9090/api/v1/otlp/v1/metrics') | trim %}
{% set domain_template = (knative.get('domain_template') or '') | trim %}
{% set lb = '{{.' %}
{% set rb = '}}' %}
{% if not domain_template %}
{% if external %}
{% set domain_template = lb ~ 'Name}}-' ~ lb ~ 'Namespace}}.' ~ lb ~ 'Domain' ~ rb %}
{% else %}
{% set domain_template = lb ~ 'Name}}.' ~ lb ~ 'Namespace}}.' ~ lb ~ 'Domain' ~ rb %}
{% endif %}
{% endif %}
{% set gateway_yaml = '- class: ' ~ gw_class ~ '\n  gateway: ' ~ gw_ns ~ '/' ~ gw_name ~ '\n  service: ' ~ gw_ns ~ '/' ~ gw_svc ~ '\n  supported-features: []\n' %}
{% set gateway_patch = {
  'data': {
    'external-gateways': gateway_yaml,
    'local-gateways': gateway_yaml,
  },
} %}
{% set network_data = {
  'ingress-class': 'gateway-api.ingress.networking.knative.dev',
  'autocreate-cluster-domain-claims': 'true',
  'domain-template': domain_template,
  'default-external-scheme': scheme,
} %}
{% set network_patch = {'data': network_data} %}
{% set features_patch = {'data': {
  'kubernetes.podspec-affinity': 'enabled',
  'kubernetes.podspec-init-containers': 'enabled',
  'kubernetes.podspec-persistent-volume-claim': 'enabled',
  'kubernetes.podspec-persistent-volume-write': 'enabled',
  'kubernetes.podspec-schedulername': 'enabled',
  'kubernetes.podspec-securitycontext': 'enabled',
  'kubernetes.podspec-tolerations': 'enabled',
  'kubernetes.podspec-volumes-emptydir': 'enabled',
  'kubernetes.podspec-fieldref': 'enabled',
  'kubernetes.containerspec-addcapabilities': 'enabled',
  'kubernetes.podspec-nodeselector': 'enabled',
  'multi-container': 'enabled',
  'kubernetes.podspec-hostipc': 'enabled',
  'kubernetes.podspec-hostnetwork': 'enabled',
}} %}
{% set autoscaler_patch = {'data': {'enable-scale-to-zero': 'true'}} %}
{% set observability_patch = {'data': {
  'metrics-protocol': 'prometheus',
  'request-metrics-protocol': 'http/protobuf',
  'request-metrics-endpoint': metrics_endpoint,
}} %}
{% set selected_domain = domain if external else (domain or 'svc.cluster.local') %}
{% set gateway_patch_file = '/var/cache/kinetic/knative-config-gateway-patch.json' %}
{% set network_patch_file = '/var/cache/kinetic/knative-config-network-patch.json' %}
{% set features_patch_file = '/var/cache/kinetic/knative-config-features-patch.json' %}
{% set autoscaler_patch_file = '/var/cache/kinetic/knative-config-autoscaler-patch.json' %}
{% set observability_patch_file = '/var/cache/kinetic/knative-config-observability-patch.json' %}

knative_config_gateway_patch:
  file.managed:
    - name: {{ gateway_patch_file }}
    - contents: {{ gateway_patch | tojson | yaml_dquote }}
    - makedirs: True
    - mode: 644

knative_config_network_patch:
  file.managed:
    - name: {{ network_patch_file }}
    - contents: {{ network_patch | tojson | yaml_dquote }}
    - makedirs: True
    - mode: 644

knative_config_features_patch:
  file.managed:
    - name: {{ features_patch_file }}
    - contents: {{ features_patch | tojson | yaml_dquote }}
    - makedirs: True
    - mode: 644

knative_config_autoscaler_patch:
  file.managed:
    - name: {{ autoscaler_patch_file }}
    - contents: {{ autoscaler_patch | tojson | yaml_dquote }}
    - makedirs: True
    - mode: 644

knative_config_observability_patch:
  file.managed:
    - name: {{ observability_patch_file }}
    - contents: {{ observability_patch | tojson | yaml_dquote }}
    - makedirs: True
    - mode: 644

configure_knative_network:
  cmd.run:
    - name: kubectl patch configmap config-network -n {{ knative_ns }} --type merge --patch-file {{ network_patch_file }}
    - require:
      - cmd: wait_knative
      - file: knative_config_network_patch

configure_knative_gateway:
  cmd.run:
    - name: kubectl patch configmap config-gateway -n {{ knative_ns }} --type merge --patch-file {{ gateway_patch_file }}
    - require:
      - cmd: wait_knative
      - file: knative_config_gateway_patch

{# Run:ai rejects inference pods that set a scheduler, node selector, GPU
   toleration, or PVC unless these flags are on. hostNetwork and hostIPC
   are in the same documented list. #}
configure_knative_features:
  cmd.run:
    - name: kubectl patch configmap config-features -n {{ knative_ns }} --type merge --patch-file {{ features_patch_file }}
    - require:
      - cmd: wait_knative
      - file: knative_config_features_patch

configure_knative_autoscaler:
  cmd.run:
    - name: kubectl patch configmap config-autoscaler -n {{ knative_ns }} --type merge --patch-file {{ autoscaler_patch_file }}
    - require:
      - cmd: wait_knative
      - file: knative_config_autoscaler_patch

{# OTLP receiver is the Prometheus the Run:ai cluster chart creates.
   The Service does not exist until that chart is installed. Knative
   keeps serving if the endpoint is down. #}
configure_knative_observability:
  cmd.run:
    - name: kubectl patch configmap config-observability -n {{ knative_ns }} --type merge --patch-file {{ observability_patch_file }}
    - require:
      - cmd: wait_knative
      - file: knative_config_observability_patch

{% if queue_image %}
{% set deployment_patch = {'data': {'queue-sidecar-image': queue_image}} %}
{% set deployment_patch_file = '/var/cache/kinetic/knative-config-deployment-patch.json' %}
knative_config_deployment_patch:
  file.managed:
    - name: {{ deployment_patch_file }}
    - contents: {{ deployment_patch | tojson | yaml_dquote }}
    - makedirs: True
    - mode: 644

{# Air gap. Default queue-proxy image is on gcr.io. #}
configure_knative_deployment:
  cmd.run:
    - name: kubectl patch configmap config-deployment -n {{ knative_ns }} --type merge --patch-file {{ deployment_patch_file }}
    - require:
      - cmd: wait_knative
      - file: knative_config_deployment_patch
{% endif %}

{% if external and not domain %}
configure_knative_domain:
  test.fail_without_changes:
    - name: config-domain
    - comment: "res-k8s:knative:domain is required for external inference. Set the wildcard base (runai-inference.mycorp.local), or set res-k8s:knative:access to cluster-local."
    - require:
      - cmd: wait_knative
{% else %}
{% set domain_patch = {'data': {selected_domain: ''}} %}
{% set domain_patch_file = '/var/cache/kinetic/knative-config-domain-patch.json' %}
knative_config_domain_patch:
  file.managed:
    - name: {{ domain_patch_file }}
    - contents: {{ domain_patch | tojson | yaml_dquote }}
    - makedirs: True
    - mode: 644

{# A data key whose name is the domain and whose value is empty is how
   Knative selects that domain. Merge cannot delete the default example.com
   key. That value is an empty string, so a jsonpath check cannot see it.
   The python check looks for the key, then the json patch removes it. #}
configure_knative_domain:
  cmd.run:
    - name: |
        kubectl patch configmap config-domain -n {{ knative_ns }} --type merge --patch-file {{ domain_patch_file }}
        if kubectl get configmap config-domain -n {{ knative_ns }} -o json | python3 -c 'import json,sys; sys.exit(0 if "example.com" in (json.load(sys.stdin).get("data") or {}) else 1)'; then
          kubectl patch configmap config-domain -n {{ knative_ns }} --type json -p '[{"op":"remove","path":"/data/example.com"}]'
        fi
    - require:
      - cmd: wait_knative
      - file: knative_config_domain_patch
{% endif %}

{# No issuer: the Gateway listener already terminates a cert that covers
   domain. Do not mint a second wildcard. #}
{% if external and domain and issuer %}
{# Run:ai names this secret runai-cluster-inference-tls-secret and, with
   HAProxy, puts it in knative-serving. TLS terminates on the Traefik
   Gateway listener, so the secret has to live in that Gateway's namespace.
   Same name. No HAProxy. SNI selects this cert over the cluster cert. #}
knative_inference_certificate:
  k8s.certmanager_certificate_present:
    - name: runai-cluster-inference-tls
    - certificate_name: runai-cluster-inference-tls
    - namespace: {{ gw_ns }}
    - secret_name: {{ tls_secret }}
    - issuer_name: {{ issuer }}
    - issuer_kind: {{ issuer_kind }}
    - common_name: {{ ('*.' ~ domain) | yaml_dquote }}
    - dns_names:
      - {{ ('*.' ~ domain) | yaml_dquote }}
    - duration: 2160h
    - renew_before: 360h

{# Append, do not replace. The listener already terminates the cluster
   cert. Traefik picks the cert by SNI. The patch file is written by python
   so the secret name is not spliced into a shell-quoted JSON string. #}
patch_knative_gateway_certificate:
  cmd.run:
    - name: |
        kubectl get gateway {{ gw_name }} -n {{ gw_ns }} -o json | python3 -c 'import json,sys; g=json.load(sys.stdin); name={{ gw_section | tojson }}; secret={{ tls_secret | tojson }}; idx=next(i for i,l in enumerate(g["spec"]["listeners"]) if l.get("name")==name); open("/var/cache/kinetic/knative-gateway-cert-patch.json","w").write(json.dumps([{"op":"add","path":"/spec/listeners/%d/tls/certificateRefs/-"%idx,"value":{"group":"","kind":"Secret","name":secret}}]))'
        kubectl patch gateway {{ gw_name }} -n {{ gw_ns }} --type json --patch-file /var/cache/kinetic/knative-gateway-cert-patch.json
    - unless: kubectl get gateway {{ gw_name }} -n {{ gw_ns }} -o json | grep -F -q {{ tls_secret | yaml_dquote }}
    - require:
      - k8s: knative_inference_certificate
{% endif %}

knative_ready:
  test.nop:
    - name: knative serving
    - require:
      - cmd: configure_knative_network
      - cmd: configure_knative_gateway
      - cmd: configure_knative_features
      - cmd: configure_knative_autoscaler
      - cmd: configure_knative_observability
{%- if external and not domain %}
      - test: configure_knative_domain
{%- else %}
      - cmd: configure_knative_domain
{%- endif %}
{%- if queue_image %}
      - cmd: configure_knative_deployment
{%- endif %}
{%- if external and domain and issuer %}
      - k8s: knative_inference_certificate
      - cmd: patch_knative_gateway_certificate
{%- endif %}
