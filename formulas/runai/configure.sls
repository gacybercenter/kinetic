include:
  - /formulas/runai/install

{# Same NGC login as the helm repo: username $oauthtoken, password from
   res-k8s:gpu:runai:ngc_api_key. The secret is the dockerconfigjson
   kubelet uses to pull from nvcr.io. Equivalent to:
     kubectl create secret docker-registry runai-reg-creds -n runai \
       --docker-server=nvcr.io \
       --docker-username='$oauthtoken' \
       --docker-password=<NGC_API_KEY> \
       --docker-email='$oauthtoken'
   Override namespace / secret name / registry under res-k8s:gpu:runai. #}
{% set runai = pillar.get('res-k8s', {}).get('gpu', {}).get('runai', {}) %}
{% set runai_ns = runai.get('namespace', 'runai') %}
{% set pull_secret = runai.get('pull_secret', 'runai-reg-creds') %}
{% set registry = runai.get('registry', 'nvcr.io') %}
{% set ngc_user = '$oauthtoken' %}
{% set ngc_key = (runai.get('ngc_api_key') or '') | trim %}
{% set admin = runai.get('admin_account') or {} %}
{% set admin_name = (admin.get('name') or '') | trim %}
{% set admin_pass = admin.get('pass') or '' %}
{% set admin_secret = admin.get('secret_name', 'runai-admin') %}
{# Control plane is a separate release from the cluster chart, installed
   in the same runai namespace. Chart values are res-k8s:gpu:runai:values:controlPlane
   (camelCase, matching the chart). #}
{% set cp_ns = runai.get('controlplane_namespace', runai_ns) %}
{% set cp_chart = runai.get('controlplane_chart', 'runai/control-plane') %}
{% set cp_release = runai.get('controlplane_release', 'runai-backend') %}
{% set runai_values = runai.get('values') or {} %}
{% set cp_version = runai.get('controlplane_version') %}
{# Chart values use controlPlane. Fall back to the old lowercase key. #}
{% set cp_values_key = 'controlPlane' if runai_values.get('controlPlane') is not none else 'controlplane' %}
{% set cp_values = runai_values.get(cp_values_key) %}
{# Cluster chart connects this Kubernetes cluster to the control plane.
   Docs: helm upgrade -i runai-cluster runai/runai-cluster -n runai
   Values include global.controlPlane.url, bootstrapToken, and cluster.uid.
   The bootstrap token expires about two hours after the UI generates it. #}
{# name, version, chart, release, and api live under values.cluster next
   to the chart values. omit_keys keeps them out of the Helm values file. #}
{% set cluster_values = runai_values.get('cluster') or {} %}
{% set cluster_chart = cluster_values.get('chart', runai.get('cluster_chart', 'runai/runai-cluster')) %}
{% set cluster_release = cluster_values.get('release', runai.get('cluster_release', 'runai-cluster')) %}
{% set cluster_version = cluster_values.get('version', runai.get('cluster_version')) %}
{% set runai_domain = ((cp_values or {}).get('global') or {}).get('domain') or '' %}
{% set runai_url = 'https://' ~ (runai_domain | trim) if runai_domain else '' %}
{% set cluster_url = (cluster_values.get('global') or {}).get('controlPlane', {}).get('url') %}
{% set runai_api = cluster_values.get('api') or runai.get('api') or {} %}
{% set api_secret_pillar = 'res-k8s:gpu:runai:values:cluster:api:client_secret' if cluster_values.get('api') else 'res-k8s:gpu:runai:api:client_secret' %}
{% set cluster_name = cluster_values.get('name', runai.get('cluster_name', 'rsc')) %}
{% set connect_version = cluster_version or cp_version %}
{% set connect_values = '/var/cache/kinetic/runai-cluster-connect.yaml' %}
{# HTTPRoutes are not chart resources. The control-plane chart can create
   Ingress or HTTPRoute objects, and both fight the Traefik Gateway this
   cluster already has. Salt owns the routes from res-k8s:gpu:runai:gateway
   unless the chart is told to own them
   (values.controlPlane.global.gatewayAPI.enabled, which is
   res-k8s:gpu:runai:values:controlPlane). TLS terminates on the Gateway
   listener (websecure on traefik-internal), so the route has no TLS block.
   Backend names and ports are the Services the chart creates. A route is
   skipped when service or port is missing. gateway_name / httproutes on
   gpu:runai are the old location. #}
{% set runai_gw = runai.get('gateway') or {} %}
{% set gw_api = ((cp_values or {}).get('global') or {}).get('gatewayAPI') or salt['pillar.get']('res-k8s:gpu:values:controlPlane:global:gatewayAPI') or {} %}
{% set gw_api_enabled = gw_api.get('enabled') if gw_api is mapping else gw_api %}
{% set chart_owns_routes = gw_api_enabled == True or (gw_api_enabled | string | lower) in ['true', 'yes', '1'] %}
{% set routes = [] if chart_owns_routes else (runai_gw.get('routes') or runai_gw.get('httproutes') or runai.get('httproutes') or []) %}
{% set route_gateway = runai_gw.get('name', runai.get('gateway_name', 'traefik-internal')) %}
{% set route_gateway_ns = runai_gw.get('namespace', runai.get('gateway_namespace', 'ingress')) %}
{% set route_section = runai_gw.get('section', runai.get('gateway_section', 'websecure')) %}
{# Traefik Middleware is namespaced, and an HTTPRoute can only ExtensionRef
   one in its own namespace. One websocket-headers per namespace that asks. #}
{% set ws_namespaces = [] %}
{% for route in routes %}
{% if route.get('websocket') %}
{% set ws_ns = route.get('namespace', cp_ns) %}
{% if ws_ns not in ws_namespaces %}
{% do ws_namespaces.append(ws_ns) %}
{% endif %}
{% endif %}
{% endfor %}

ensure_runai_repo:
  k8s_helm.helm_repo_present:
    - repo_name: runai
    - repo_url: https://helm.ngc.nvidia.com/nvidia/runai
    - username: "$oauthtoken"
    - password_pillar: res-k8s:gpu:runai:ngc_api_key

{# kube-prometheus-stack ships the operator and its CRDs. Helm v3 installs
   CRDs on the first release and never upgrades them, and a client-side apply
   fails because the CRDs exceed the last-applied-configuration annotation
   limit. Server-side apply is the README's path, then the release installs
   the operator. crds.enabled stays false so the release does not fight that
   the apply. The nil selector flags make Prometheus scrape Run:ai monitors,
   which do not carry this release's label. The chart default for
   maximumStartupDurationSeconds is 0, and the CRD rejects that (minimum 60).
   prometheus_crds_version pins both the CRDs and the operator chart.
   res-k8s:gpu:runai:prometheus:values is extra chart values (storage,
   Grafana). --set wins over that dict. #}
{% set prom = runai.get('prometheus') or {} %}
{% set prom_ns = prom.get('namespace', 'monitoring') %}
{% set prom_release = prom.get('release', 'kube-prometheus-stack') %}
{% set prom_crds_version = (prom.get('version') or runai.get('prometheus_crds_version') or '') | trim %}
{% set prom_crds_chart = 'kube-prometheus-stack' ~ (' --version ' ~ prom_crds_version if prom_crds_version else '') %}
{% set prom_values = prom.get('values') or {} %}

ensure_prometheus_repo:
  k8s_helm.helm_repo_present:
    - repo_name: prometheus-community
    - repo_url: https://prometheus-community.github.io/helm-charts

ensure_prometheus_namespace:
  k8s.namespace_present:
    - namespace: {{ prom_ns }}

install_prometheus_crds:
  cmd.run:
    - name: helm show crds prometheus-community/{{ prom_crds_chart }} | kubectl apply --server-side --force-conflicts -f -
    - require:
      - k8s_helm: ensure_prometheus_repo

install_kube_prometheus_stack:
  k8s_helm.helm_release_present:
    - release_name: {{ prom_release }}
    - chart_name: prometheus-community/kube-prometheus-stack
    - namespace: {{ prom_ns }}
{%- if prom_values %}
    - values_dict: {{ prom_values | tojson }}
{%- endif %}
{%- if prom_crds_version %}
    - version: {{ prom_crds_version | yaml_dquote }}
{%- endif %}
    - set_values:
      - crds.enabled=false
      - prometheus.prometheusSpec.maximumStartupDurationSeconds=600
      - prometheus.prometheusSpec.serviceMonitorSelectorNilUsesHelmValues=false
      - prometheus.prometheusSpec.podMonitorSelectorNilUsesHelmValues=false
      - prometheus.prometheusSpec.probeSelectorNilUsesHelmValues=false
      - prometheus.prometheusSpec.ruleSelectorNilUsesHelmValues=false
    - wait: true
    - wait_timeout: 900
    - wait_interval: 15
    - require:
      - k8s_helm: ensure_prometheus_repo
      - k8s: ensure_prometheus_namespace
      - cmd: install_prometheus_crds

ensure_runai_namespace:
  k8s.namespace_present:
    - namespace: {{ runai_ns }}

{# The cluster pre-install hook calls the public control-plane URL. That
   cert is signed by the cyberrange CA, which is not in the image trust
   store. Run:ai reads the chain from secret runai-ca-cert key
   runai-ca.pem, but only when global.customCA.enabled=true. The bundle is
   the trust-manager ConfigMap already copied into this namespace. #}
{% set ca_cm = ((pillar.get('res-k8s') or {}).get('rsc-cert-ca') or {}).get('name', 'rsc-cert-ca') %}
{% set runai_ca = salt['kinetic_k8s.get_configmap_value'](runai_ns, ca_cm, 'ca.crt', '') %}
{# Requisite module has to match the rendered state. A missing CA or NGC
   key is test.fail_without_changes, not a k8s state. #}
{% set ca_req = 'k8s' if (runai_ca | trim) else 'test' %}
{% set pull_req = 'k8s' if ngc_key else 'test' %}
{% set register_req = 'runai' if (runai_api.get('client_id') and runai_api.get('client_secret') and runai_url and connect_version) else 'test' %}
{% if not (runai_ca | trim) %}
ensure_runai_ca_secret:
  test.fail_without_changes:
    - name: runai-ca-cert
    - comment: "ConfigMap {{ ca_cm }} in {{ runai_ns }} has no ca.crt. The cluster hook needs that chain in secret runai-ca-cert key runai-ca.pem."
    - require:
      - k8s: ensure_runai_namespace
{% else %}
ensure_runai_ca_secret:
  k8s.secret_present:
    - secret_name: runai-ca-cert
    - namespace: {{ runai_ns }}
    - secret_type: Opaque
    - labels:
        app.kubernetes.io/managed-by: Helm
        run.ai/cluster-wide: "true"
        run.ai/name: runai-ca-cert
    - annotations:
        meta.helm.sh/release-name: {{ cp_release }}
        meta.helm.sh/release-namespace: {{ cp_ns }}
    - data:
        runai-ca.pem: {{ runai_ca | yaml_dquote }}
    - require:
      - k8s: ensure_runai_namespace
{% endif %}

{% if not ngc_key %}
ensure_runai_pull_secret:
  test.fail_without_changes:
    - name: {{ pull_secret }}
    - comment: "res-k8s:gpu:runai:ngc_api_key is missing or empty. The nvcr.io pull secret needs the same NGC API key as the helm repo."
{% else %}
{# containerd looks up nvcr.io; some NGC examples key the secret as
   https://nvcr.io. Store both unless registry is overridden. #}
{% set registries = [registry] %}
{% if registry == 'nvcr.io' %}
{% do registries.append('https://nvcr.io') %}
{% endif %}
{% set auths = {} %}
{% for server in registries %}
{% do auths.update({server: {
  'username': ngc_user,
  'password': ngc_key,
  'email': ngc_user,
  'auth': (ngc_user ~ ':' ~ ngc_key) | base64_encode,
}}) %}
{% endfor %}
{% set dockerconfig = {'auths': auths} %}
ensure_runai_pull_secret:
  k8s.secret_present:
    - secret_name: {{ pull_secret }}
    - namespace: {{ runai_ns }}
    - secret_type: kubernetes.io/dockerconfigjson
    - data:
        .dockerconfigjson: {{ dockerconfig | tojson | yaml_dquote }}
    - require:
      - k8s: ensure_runai_namespace
{% endif %}

{# Control-plane login. Pillar is GPG-encrypted; the renderer decrypts it
   before this state renders. Keys match the keycloak-admin secret. #}
{% if not admin_name or not (admin_pass | trim) %}
ensure_runai_admin_secret:
  test.fail_without_changes:
    - name: {{ admin_secret }}
    - comment: "res-k8s:gpu:runai:admin_account needs name and pass."
{% else %}
ensure_runai_admin_secret:
  k8s.secret_present:
    - secret_name: {{ admin_secret }}
    - namespace: {{ runai_ns }}
    - secret_type: Opaque
    - data:
        username: {{ admin_name | trim | yaml_dquote }}
        password: {{ admin_pass | trim | yaml_dquote }}
    - require:
      - k8s: ensure_runai_namespace
{% endif %}
{% for ws_ns in ws_namespaces %}
runai_websocket_middleware_{{ ws_ns }}:
  k8s.middleware_present:
    - name: websocket-headers
    - namespace: {{ ws_ns }}
    - headers:
        customRequestHeaders:
          Connection: {{ 'Upgrade' | yaml_dquote }}
          Upgrade: {{ 'websocket' | yaml_dquote }}
    - require:
      - k8s: ensure_runai_namespace
{% endfor %}

{% for route in routes %}
{% set route_name = route.get('name') %}
{% set route_ns = route.get('namespace', cp_ns) %}
{% set route_hosts = route.get('hostnames') or [] %}
{% set route_svc = route.get('service') %}
{% set route_port = route.get('port') %}
{% set route_path = route.get('path', '/') %}
{% set route_ws = route.get('websocket') %}
{% if route_name and route_svc and route_port and route_hosts %}
runai_httproute_{{ route_name }}:
  k8s.httproute_present:
    - name: {{ route_name }}
    - namespace: {{ route_ns }}
    - parent_refs:
        - name: {{ route.get('gateway_name', route_gateway) }}
          namespace: {{ route.get('gateway_namespace', route_gateway_ns) }}
          sectionName: {{ route.get('gateway_section', route_section) }}
    - hostnames: {{ route_hosts | tojson }}
    - rules:
        - matches:
            - path:
                type: PathPrefix
                value: {{ route_path | yaml_dquote }}
{%- if route_ws %}
          filters:
            - type: ExtensionRef
              extensionRef:
                group: traefik.io
                kind: Middleware
                name: websocket-headers
{%- endif %}
          backendRefs:
            - name: {{ route_svc }}
              port: {{ route_port }}
    - require:
      - k8s: ensure_runai_namespace
{%- if route_ws %}
      - k8s: runai_websocket_middleware_{{ route_ns }}
{%- endif %}
{% else %}
runai_httproute_{{ route_name or loop.index }}:
  test.fail_without_changes:
    - name: {{ route_name or 'runai-httproute' }}
    - comment: "res-k8s:gpu:runai:gateway:routes entries need name, service, port, and hostnames."
{% endif %}
{% endfor %}

{% if not cp_values %}
install_runai_backend:
  test.fail_without_changes:
    - name: {{ cp_release }}
    - comment: "res-k8s:gpu:runai:values:controlPlane is missing. That dict is passed to helm as the control-plane chart values."
{% else %}
{# Routes first. The control-plane upgrade probes its public URL, and that
   path is the HTTPRoute on the Traefik Gateway. #}
install_runai_backend:
  k8s_helm.helm_release_present:
    - release_name: {{ cp_release }}
    - chart_name: {{ cp_chart | yaml_dquote }}
    - namespace: {{ cp_ns }}
    - pillar_key: res-k8s:gpu:runai:values:{{ cp_values_key }}
{%- if cp_version %}
    - version: {{ cp_version | yaml_dquote }}
{%- endif %}
    - wait: true
    - wait_timeout: 900
    - wait_interval: 15
    - require:
      - k8s_helm: ensure_runai_repo
      - k8s_helm: install_kube_prometheus_stack
      - k8s: ensure_runai_namespace
      - {{ pull_req }}: ensure_runai_pull_secret
      - {{ ca_req }}: ensure_runai_ca_secret
{%- for route in routes %}
{%- set req_name = route.get('name') %}
{%- if req_name and route.get('service') and route.get('port') and route.get('hostnames') %}
      - k8s: runai_httproute_{{ req_name }}
{%- else %}
      - test: runai_httproute_{{ req_name or loop.index }}
{%- endif %}
{%- endfor %}
{% endif %}

{# Backend helm --wait is off. This polls the Management API, registers
   the cluster, and writes cluster.uid plus a fresh bootstrapToken. That
   token expires in about two hours and is not put in the state comment. #}
{% if not runai_api.get('client_id') or not runai_api.get('client_secret') or not runai_url or not connect_version %}
register_runai_cluster:
  test.fail_without_changes:
    - name: {{ cluster_name }}
    - comment: "res-k8s:gpu:runai:values:cluster:api needs client_id and client_secret, values.controlPlane.global.domain, and values.cluster.version or controlplane_version."
    - require:
      - k8s_helm: install_runai_backend
{% else %}
register_runai_cluster:
  runai.cluster_connect_present:
    - name: {{ cluster_name }}
    - runai_url: {{ runai_url | yaml_dquote }}
    - client_id: {{ runai_api['client_id'] | yaml_dquote }}
    - client_secret_pillar: {{ api_secret_pillar }}
    - domain: {{ (runai_domain | trim) | yaml_dquote }}
    - version: {{ connect_version | yaml_dquote }}
{%- if cluster_url %}
    - cluster_url: {{ cluster_url | yaml_dquote }}
{%- endif %}
    - values_path: {{ connect_values }}
    - wait_timeout: 900
    - wait_interval: 15
    - verify: false
    - require:
      - k8s_helm: install_runai_backend
{% endif %}

{# SSO group admins gets System administrator on this cluster. The role id
   is looked up. The cluster must already be registered so the scope UUID
   exists. The groups claim is matched later, at login. #}
{% if runai_api.get('client_id') and runai_api.get('client_secret') and runai_url and connect_version %}
runai_admins_system_admin:
  runai.access_rule_present:
    - name: admins-system-admin
    - runai_url: {{ runai_url | yaml_dquote }}
    - client_id: {{ runai_api['client_id'] | yaml_dquote }}
    - client_secret_pillar: {{ api_secret_pillar }}
    - cluster_name: {{ cluster_name | yaml_dquote }}
    - group: admins
    - role_name: System administrator
    - verify: false
    - require:
      - runai: register_runai_cluster
{% endif %}

{% if not cluster_values %}
install_runai_cluster:
  test.fail_without_changes:
    - name: {{ cluster_release }}
    - comment: "res-k8s:gpu:runai:values:cluster is missing. That dict is passed to helm as the cluster chart values."
    - require:
      - test: knative_ready
{% else %}
install_runai_cluster:
  k8s_helm.helm_release_present:
    - release_name: {{ cluster_release }}
    - chart_name: {{ cluster_chart | yaml_dquote }}
    - namespace: {{ runai_ns }}
    - pillar_key: res-k8s:gpu:runai:values:cluster
    - omit_keys:
      - name
      - version
      - chart
      - release
      - api
    - values_files:
      - {{ connect_values }}
{%- if cluster_version %}
    - version: {{ cluster_version | yaml_dquote }}
{%- endif %}
    - set_values:
      - global.customCA.enabled=true
    - wait: false
    - wait_timeout: 900
    - wait_interval: 15
    - require:
      - k8s_helm: ensure_runai_repo
      - k8s_helm: install_kube_prometheus_stack
      - k8s: ensure_runai_namespace
      - {{ pull_req }}: ensure_runai_pull_secret
      - {{ ca_req }}: ensure_runai_ca_secret
      - {{ register_req }}: register_runai_cluster
      - test: knative_ready
{% endif %}

{# Run:ai's embedded Keycloak brokers into realm rsc as this client.
   provider_metadata_url is the discovery document Run:ai consumes; it is
   not a client field. logout_redirect is post.logout.redirect.uris.
   A public broker must not force PKCE: the identity-provider redirect
   does not send code_challenge unless that IdP is configured for it. #}
{% set oidc = runai.get('oidc_client') or {} %}
{% set broker = oidc.get('runai') or {} %}
{% set kc = pillar.get('res-k8s', {}).get('keycloak', {}) %}
{% set kc_conn = kc.get('connection', {}) %}
{% set kc_realm = broker.get('realm', 'rsc') %}
{% set broker_id = broker.get('client_id', 'runai-broker') %}
{% set logout_uris = broker.get('logout_redirect', broker.get('post_logout_redirect_uris', [])) %}
{% set broker_public = broker.get('public_client', True) %}
{% set broker_secret = (broker.get('secret') or '') | trim %}

{% if not broker %}
runai_keycloak_broker_client:
  test.fail_without_changes:
    - name: runai-broker
    - comment: "res-k8s:gpu:runai:oidc_client:runai is missing."
{% else %}
runai_keycloak_broker_client:
  keycloak.client_present:
    - name: {{ broker_id }}
    - realm: {{ kc_realm }}
    - client_id: {{ broker_id }}
    - client_name: {{ broker.get('client_name', 'Run:ai Broker') | yaml_dquote }}
    - description: "Run:ai identity broker client"
    - enabled: {{ broker.get('enabled', True) }}
    - protocol: openid-connect
    - public_client: {{ broker_public }}
    - standard_flow_enabled: {{ broker.get('standard_flow_enabled', True) }}
    - direct_access_grants_enabled: {{ broker.get('direct_access_grants_enabled', False) }}
    - service_accounts_enabled: {{ broker.get('service_accounts_enabled', False) }}
    - authorization_services_enabled: {{ broker.get('authorization_services_enabled', False) }}
{%- if broker.get('redirect_uris') %}
    - redirect_uris: {{ broker.get('redirect_uris') | tojson }}
{%- endif %}
{%- if logout_uris %}
    - attributes:
        post.logout.redirect.uris: {{ logout_uris | join('##') | yaml_dquote }}
{%- endif %}
{%- if broker.get('pkce_code_challenge_method') is not none %}
    - pkce_code_challenge_method: {{ broker.get('pkce_code_challenge_method') | yaml_dquote }}
{%- elif broker_public %}
    - pkce_code_challenge_method: ""
{%- endif %}
{# publicClient and secret together is unusual. Run:ai's broker
   still sends the client secret, so set it even when the client is public. #}
{%- if broker_secret %}
    - secret: {{ broker.get('secret') | yaml_dquote }}
{%- endif %}
    - keycloak_addr: {{ kc_conn.get('keycloak_addr', 'k8s://keycloak/keycloak-service:8443') }}
    - namespace: {{ kc_conn.get('namespace', 'keycloak') }}
    - secret_name: {{ kc_conn.get('secret_name', 'keycloak-admin') }}
    - verify: {{ kc_conn.get('verify', False) }}

{% for scope_name in broker.get('default_client_scopes', []) %}
runai_keycloak_broker_client_default_scope_{{ scope_name }}:
  keycloak.client_default_scope_present:
    - name: {{ broker_id }}
    - realm: {{ kc_realm }}
    - scope_name: {{ scope_name }}
    - client_id: {{ broker_id }}
    - keycloak_addr: {{ kc_conn.get('keycloak_addr', 'k8s://keycloak/keycloak-service:8443') }}
    - namespace: {{ kc_conn.get('namespace', 'keycloak') }}
    - secret_name: {{ kc_conn.get('secret_name', 'keycloak-admin') }}
    - verify: {{ kc_conn.get('verify', False) }}
    - require:
      - keycloak: runai_keycloak_broker_client
{% endfor %}

{# Group membership has to be in the token the broker issues. full.path is
   off so the claim value is admins, which is what the Run:ai access rule
   matches. userinfo is included because the embedded IdP reads that. #}
runai_keycloak_broker_groups_mapper:
  keycloak.protocol_mapper_present:
    - name: groups
    - realm: {{ kc_realm }}
    - client_id: {{ broker_id }}
    - protocol_mapper: oidc-group-membership-mapper
    - config:
        claim.name: groups
        full.path: "false"
        id.token.claim: "true"
        access.token.claim: "true"
        userinfo.token.claim: "true"
    - keycloak_addr: {{ kc_conn.get('keycloak_addr', 'k8s://keycloak/keycloak-service:8443') }}
    - namespace: {{ kc_conn.get('namespace', 'keycloak') }}
    - secret_name: {{ kc_conn.get('secret_name', 'keycloak-admin') }}
    - verify: {{ kc_conn.get('verify', False) }}
    - require:
      - keycloak: runai_keycloak_broker_client
{% endif %}

{# IdP on the Keycloak embedded in Run:ai, brokering to realm rsc.
   That Keycloak still serves /auth, so api_prefix defaults to auth.
   Login is against realm master. The chart admin is split:
   KEYCLOAK_ADMIN in runai-backend-keycloakx, KEYCLOAK_ADMIN_PASSWORD
   in runai-backend-gen-keycloakx. That is not runai-admin.
   The API server service proxy drops Authorization, so an in-cluster
   call gets a token and then 401s on the admin API. Use the public
   domain from the control-plane values so the bearer is delivered. #}
{% set idp = oidc.get('runai_idp') or {} %}
{% set idp_conn = idp.get('connection') or {} %}
{% set idp_alias = idp.get('alias', 'rsc-oidc') %}
{% set idp_auth = idp.get('auth_url', '') %}
{% set idp_issuer = idp_auth.replace('/protocol/openid-connect/auth', '').rstrip('/') %}
{% set idp_userinfo_given = idp.get('user_info_url', '') %}
{% set idp_userinfo = idp_issuer ~ '/protocol/openid-connect/userinfo' if idp_userinfo_given.endswith('/logout') else idp_userinfo_given %}
{% set idp_logout = idp_userinfo_given if idp_userinfo_given.endswith('/logout') else idp.get('logout_url', idp_issuer ~ '/protocol/openid-connect/logout') %}
{% set idp_config = {
  'clientId': broker_id,
  'clientSecret': broker.get('secret') or '',
  'clientAuthMethod': 'client_secret_post',
  'defaultScope': idp.get('default_scopes', 'openid profile email groups'),
  'syncMode': idp.get('sync_mode', 'IMPORT'),
  'authorizationUrl': idp_auth,
  'tokenUrl': idp.get('token_url', ''),
  'userInfoUrl': idp_userinfo,
  'logoutUrl': idp_logout,
  'issuer': idp.get('issuer', idp_issuer),
  'validateSignature': 'true' if idp.get('valid_sigs', True) else 'false',
  'useJwksUrl': 'true' if idp.get('use_jwks_url', True) else 'false',
  'jwksUrl': idp.get('jwks_url', idp_issuer ~ '/protocol/openid-connect/certs'),
  'pkceEnabled': 'false',
} %}

{% set cp_global = (cp_values or {}).get('global') or {} %}
{% set runai_domain = (cp_global.get('domain') or '') | trim %}
{# A k8s:// address drops Authorization on the admin API. Prefer the
   public domain even if connection.keycloak_addr is still the service proxy.
   An explicit https URL is kept. #}
{% set idp_addr = idp_conn.get('keycloak_addr') or '' %}
{% if idp_addr.startswith('https://') %}
{% elif runai_domain %}
{% set idp_addr = 'https://' ~ runai_domain %}
{% else %}
{% set idp_addr = 'k8s://' ~ runai_ns ~ '/http:keycloak-http:80' %}
{% endif %}
{% set idp_user_secret = idp_conn.get('username_secret', 'runai-backend-keycloakx') %}
{% set idp_pass_secret = idp_conn.get('password_secret', 'runai-backend-gen-keycloakx') %}
{% set idp_user_key = idp_conn.get('username_key', 'KEYCLOAK_ADMIN') %}
{% set idp_pass_key = idp_conn.get('password_key', 'KEYCLOAK_ADMIN_PASSWORD') %}

{% if not idp %}
{% elif not broker_secret %}
runai_keycloak_idp:
  test.fail_without_changes:
    - name: {{ idp_alias }}
    - comment: "oidc_client.runai.secret is the broker client secret sent as clientSecret. The chart admin is KEYCLOAK_ADMIN and KEYCLOAK_ADMIN_PASSWORD, not connection.secret_name."
{% else %}
runai_keycloak_idp:
  keycloak.identity_provider_present:
    - name: {{ idp_alias }}
    - realm: {{ idp_conn.get('realm', 'runai') }}
    - alias: {{ idp_alias }}
    - provider_id: oidc
    - display_name: {{ idp.get('display_name', 'RSC Login') | yaml_dquote }}
    - enabled: {{ idp.get('enabled', True) }}
    - trust_email: {{ idp.get('trust_email', True) }}
    - first_broker_login_flow: {{ idp.get('first_login_flow', 'first broker login') | yaml_dquote }}
    - config: {{ idp_config | tojson }}
    - keycloak_addr: {{ idp_addr | yaml_dquote }}
    - namespace: {{ idp_conn.get('namespace', runai_ns) }}
    - username_secret: {{ idp_user_secret }}
    - password_secret: {{ idp_pass_secret }}
    - username_key: {{ idp_user_key }}
    - password_key: {{ idp_pass_key }}
    - verify: {{ idp_conn.get('verify', False) }}
    - api_prefix: {{ idp_conn.get('api_prefix', 'auth') }}
    - require:
      - keycloak: runai_keycloak_broker_client

{# Copies the groups claim from the rsc token onto the GROUPS user
   attribute. Run:ai access rules match that attribute. FORCE replaces it
   on every login, so a removed group does not stick. #}
runai_keycloak_idp_groups_mapper:
  keycloak.identity_provider_mapper_present:
    - name: groups
    - realm: {{ idp_conn.get('realm', 'runai') }}
    - alias: {{ idp_alias }}
    - identity_provider_mapper: oidc-user-attribute-idp-mapper
    - config:
        claim: groups
        user.attribute: GROUPS
        syncMode: FORCE
    - keycloak_addr: {{ idp_addr | yaml_dquote }}
    - namespace: {{ idp_conn.get('namespace', runai_ns) }}
    - username_secret: {{ idp_user_secret }}
    - password_secret: {{ idp_pass_secret }}
    - username_key: {{ idp_user_key }}
    - password_key: {{ idp_pass_key }}
    - verify: {{ idp_conn.get('verify', False) }}
    - api_prefix: {{ idp_conn.get('api_prefix', 'auth') }}
    - require:
      - keycloak: runai_keycloak_idp
{% endif %}
