# -*- coding: utf-8 -*-
"""
SaltStack execution module for interacting with OpenSearch.

This module provides functions to manage OpenSearch resources like indices,
roles, and user mappings.

Roles and user/role bindings are managed via the OpenSearch Kubernetes
Operator's Custom Resources (OpensearchRole, OpensearchUserRoleBinding -
opensearch.org/v1) instead of calling the OpenSearch Security REST API
directly. Index creation and cluster health checks have no equivalent CRD in
the operator (only OpensearchIndexTemplate/OpensearchComponentTemplate exist
for templates, not one-off indices), so those still talk to the OpenSearch
HTTP API directly.
"""

import json

import requests
from requests.auth import HTTPBasicAuth

try:
    from kubernetes import client, config
    from kubernetes.client.rest import ApiException

    HAS_KUBERNETES = True
except ImportError:
    HAS_KUBERNETES = False

__virtualname__ = "kinetic-os"


def __virtual__():
    """
    Check if the requests library is available.
    """
    try:
        import requests

        return __virtualname__
    except ImportError:
        return (
            False,
            'The requests library is not installed. Please install it using "pip install requests".',
        )


def _load_k8s_config():
    """Load Kubernetes configuration, preferring in-cluster config then kubeconfig."""
    try:
        config.load_incluster_config()
    except config.ConfigException:
        config.load_kube_config()


def check_health(
    admin_user="admin",
    admin_password=None,
    host="https://api.logger.services.gacyberrange.org:443",
):
    """
    Check the health of the OpenSearch cluster.
    """
    try:
        if admin_password is None:
            admin_password = __salt__["pillar.get"]("opensearch_admin_password", "")
        url = f"{host}/_cluster/health"
        response = requests.get(
            url, auth=HTTPBasicAuth(admin_user, admin_password), verify=False
        )
        response.raise_for_status()
        data = response.json()
        status = data.get("status", "unknown")
        healthy = status in ["green", "yellow"]
        return {
            "success": True,
            "healthy": healthy,
            "message": f"Cluster health: {status}",
        }
    except Exception as e:
        return {
            "success": False,
            "healthy": False,
            "message": f"Failed to check cluster health: {str(e)[:100]}...",
        }


def create_index(
    index_name,
    admin_user="admin",
    admin_password=None,
    host="https://api.logger.services.gacyberrange.org:443",
    shards=1,
    replicas=1,
):
    """
    Create an index in OpenSearch if it doesn't exist.
    """
    try:
        if admin_password is None:
            admin_password = __salt__["pillar.get"]("opensearch_admin_password", "")
        url = f"{host}/{index_name}"
        # Check if index exists
        check_response = requests.head(
            url, auth=HTTPBasicAuth(admin_user, admin_password), verify=False
        )
        if check_response.status_code == 200:
            return {
                "success": True,
                "created": False,
                "message": f"Index {index_name} already exists",
            }
        # Create index if it doesn't exist
        payload = {
            "settings": {
                "index": {"number_of_shards": shards, "number_of_replicas": replicas}
            },
            "mappings": {
                "dynamic": "true",
                "_source": {"enabled": True},
                "properties": {
                    "time": {
                        "type": "date",
                        "format": "yyyy-MM-dd'T'HH:mm:ss.SSSZ||epoch_millis",
                    },
                    "log": {"type": "text"},
                    "tag": {"type": "keyword"},
                },
            },
        }
        response = requests.put(
            url,
            auth=HTTPBasicAuth(admin_user, admin_password),
            json=payload,
            verify=False,
        )
        response.raise_for_status()
        return {
            "success": True,
            "created": True,
            "message": f"Index {index_name} created successfully",
        }
    except Exception as e:
        return {
            "success": False,
            "created": False,
            "message": f"Failed to create index {index_name}: {str(e)[:100]}...",
        }


def create_role(
    index_name=None,
    role_name="fluentbit_role",
    namespace="efk",
    cluster_name="opensearch",
    cluster_permissions=None,
    index_allowed_actions=None,
    tenant_patterns=None,
    tenant_allowed_actions=None,
    index_patterns=None,
):
    """
    Ensure an OpensearchRole Custom Resource exists with permissions for a specific index.

    This creates/updates an `OpensearchRole` (opensearch.org/v1) Custom Resource that the
    OpenSearch Kubernetes Operator reconciles into the cluster's security config, instead
    of calling the OpenSearch Security REST API directly.

    Args:
        index_name (str): Index name/pattern prefix to grant permissions on. A trailing
            "*" is appended automatically (e.g. "openldap-audit-logs-" becomes
            "openldap-audit-logs-*"). Ignored when index_patterns is set.
        role_name (str): Name of the OpensearchRole resource (and the resulting
            OpenSearch role). Must be a valid DNS-1123 name.
        namespace (str): Namespace to create the OpensearchRole in. Must match the
            namespace of the OpenSearchCluster it targets.
        cluster_name (str): Name of the OpenSearchCluster this role applies to.
        cluster_permissions (list, optional): Cluster-level permissions. Defaults to
            ["cluster_composite_ops", "indices_monitor"].
        index_allowed_actions (list, optional): Allowed actions for the index pattern.
            Defaults to a standard read/write/manage/create set.
        tenant_patterns (list, optional): Tenant patterns to grant tenant permissions for.
            If omitted, no tenantPermissions block is added.
        tenant_allowed_actions (list, optional): Allowed actions for the tenant patterns.
            Defaults to ["kibana_all_read"] when tenant_patterns is set.
        index_patterns (list, optional): Exact index patterns (no auto-appended "*").
            Use this when a role needs multiple patterns or a name that must not
            gain a trailing wildcard (e.g. ".opendistro-alerting-config").

    Returns:
        dict: A dictionary with 'success' (bool), 'updated' (bool), and 'message' (str).
    """
    if not HAS_KUBERNETES:
        return {
            "success": False,
            "updated": False,
            "message": 'The kubernetes python library is not installed. Please install it using "pip install kubernetes".',
        }

    if index_patterns:
        patterns = list(index_patterns)
    elif index_name:
        patterns = [f"{index_name}*"]
    else:
        return {
            "success": False,
            "updated": False,
            "message": "create_role requires index_name or index_patterns",
        }

    try:
        _load_k8s_config()
        custom_api = client.CustomObjectsApi()
        group = "opensearch.org"
        version = "v1"
        plural = "opensearchroles"

        spec = {
            "opensearchCluster": {"name": cluster_name},
            "clusterPermissions": cluster_permissions
            or ["cluster_composite_ops", "indices_monitor"],
            "indexPermissions": [
                {
                    "indexPatterns": patterns,
                    "allowedActions": index_allowed_actions
                    or [
                        "read",
                        "write",
                        "manage",
                        "indices:data/write/index",
                        "indices:data/write/bulk",
                        "indices:admin/create",
                    ],
                }
            ],
        }
        if tenant_patterns:
            spec["tenantPermissions"] = [
                {
                    "tenantPatterns": tenant_patterns,
                    "allowedActions": tenant_allowed_actions or ["kibana_all_read"],
                }
            ]

        body = {
            "apiVersion": f"{group}/{version}",
            "kind": "OpensearchRole",
            "metadata": {"name": role_name, "namespace": namespace},
            "spec": spec,
        }

        try:
            existing = custom_api.get_namespaced_custom_object(
                group=group,
                version=version,
                namespace=namespace,
                plural=plural,
                name=role_name,
            )
            if existing.get("spec") == spec:
                return {
                    "success": True,
                    "updated": False,
                    "message": f"OpensearchRole {role_name} already up-to-date",
                }
            body["metadata"]["resourceVersion"] = existing["metadata"][
                "resourceVersion"
            ]
            custom_api.replace_namespaced_custom_object(
                group=group,
                version=version,
                namespace=namespace,
                plural=plural,
                name=role_name,
                body=body,
            )
            return {
                "success": True,
                "updated": True,
                "message": f"OpensearchRole {role_name} updated",
            }
        except ApiException as e:
            if e.status == 404:
                custom_api.create_namespaced_custom_object(
                    group=group,
                    version=version,
                    namespace=namespace,
                    plural=plural,
                    body=body,
                )
                return {
                    "success": True,
                    "updated": True,
                    "message": f"OpensearchRole {role_name} created",
                }
            return {
                "success": False,
                "updated": False,
                "message": f"Failed to create/update OpensearchRole {role_name}: {str(e)}",
            }
    except Exception as e:
        return {
            "success": False,
            "updated": False,
            "message": f"Failed to create/update OpensearchRole {role_name}: {str(e)}",
        }


def map_user_to_role(
    role_name="fluentbit_role",
    user_name=None,
    namespace="efk",
    cluster_name="opensearch",
    backend_roles=None,
):
    """
    Ensure an OpensearchUserRoleBinding Custom Resource maps a user to a role.

    This creates/updates an `OpensearchUserRoleBinding` (opensearch.org/v1) Custom
    Resource that the OpenSearch Kubernetes Operator reconciles into the cluster's
    security config, instead of calling the OpenSearch Security REST API directly.

    Args:
        role_name (str): Name of the OpensearchRole (or built-in role) to bind.
        user_name (str): Name of the OpenSearch user to bind to the role. Optional
            when backend_roles is set (backend-role-only mapping).
        namespace (str): Namespace to create the OpensearchUserRoleBinding in. Must
            match the namespace of the OpenSearchCluster it targets.
        cluster_name (str): Name of the OpenSearchCluster this binding applies to.
        backend_roles (list, optional): Backend roles to also bind to the role.

    Returns:
        dict: A dictionary with 'success' (bool), 'updated' (bool), and 'message' (str).
    """
    if not HAS_KUBERNETES:
        return {
            "success": False,
            "updated": False,
            "message": 'The kubernetes python library is not installed. Please install it using "pip install kubernetes".',
        }

    if not user_name and not backend_roles:
        return {
            "success": False,
            "updated": False,
            "message": "map_user_to_role requires user_name or backend_roles",
        }

    binding_name = f"{role_name}-{user_name}" if user_name else f"{role_name}-backend"

    try:
        _load_k8s_config()
        custom_api = client.CustomObjectsApi()
        group = "opensearch.org"
        version = "v1"
        plural = "opensearchuserrolebindings"

        spec = {
            "opensearchCluster": {"name": cluster_name},
            "roles": [role_name],
        }
        if user_name:
            spec["users"] = [user_name]
        if backend_roles:
            spec["backendRoles"] = backend_roles

        body = {
            "apiVersion": f"{group}/{version}",
            "kind": "OpensearchUserRoleBinding",
            "metadata": {"name": binding_name, "namespace": namespace},
            "spec": spec,
        }

        try:
            existing = custom_api.get_namespaced_custom_object(
                group=group,
                version=version,
                namespace=namespace,
                plural=plural,
                name=binding_name,
            )
            if existing.get("spec") == spec:
                return {
                    "success": True,
                    "updated": False,
                    "message": f"OpensearchUserRoleBinding {binding_name} already up-to-date",
                }
            body["metadata"]["resourceVersion"] = existing["metadata"][
                "resourceVersion"
            ]
            custom_api.replace_namespaced_custom_object(
                group=group,
                version=version,
                namespace=namespace,
                plural=plural,
                name=binding_name,
                body=body,
            )
            return {
                "success": True,
                "updated": True,
                "message": f"OpensearchUserRoleBinding {binding_name} updated",
            }
        except ApiException as e:
            if e.status == 404:
                custom_api.create_namespaced_custom_object(
                    group=group,
                    version=version,
                    namespace=namespace,
                    plural=plural,
                    body=body,
                )
                return {
                    "success": True,
                    "updated": True,
                    "message": f"OpensearchUserRoleBinding {binding_name} created",
                }
            return {
                "success": False,
                "updated": False,
                "message": f"Failed to create/update OpensearchUserRoleBinding {binding_name}: {str(e)[:150]}",
            }
    except Exception as e:
        return {
            "success": False,
            "updated": False,
            "message": f"Failed to create/update OpensearchUserRoleBinding {binding_name}: {str(e)[:150]}",
        }


_MONITOR_RUNTIME_KEYS = (
    "enabled_time",
    "last_update_time",
    "user",
    "schema_version",
    "id",
    "monitor_id",
)


def _os_admin_auth(admin_user, admin_password):
    """Return (user, password) using pillar when password is omitted."""
    if admin_password is None:
        admin_password = __salt__["pillar.get"]("opensearch_admin_password", "")
    return admin_user, admin_password


def _iter_monitor_hits(data):
    """Yield (id, monitor_body) from a monitors/_search response."""
    hits = (data.get("hits") or {}).get("hits") or []
    for hit in hits:
        source = hit.get("_source") or {}
        if isinstance(source.get("monitor"), dict):
            monitor = source["monitor"]
        else:
            monitor = source
        yield hit.get("_id"), monitor


def _comparable_monitor(body):
    """Strip runtime fields so create vs existing can be compared."""
    if not isinstance(body, dict):
        return {}
    comparable = {k: v for k, v in body.items() if k not in _MONITOR_RUNTIME_KEYS}
    triggers = []
    for trigger in comparable.get("triggers") or []:
        if isinstance(trigger, dict):
            triggers.append({k: v for k, v in trigger.items() if k != "id"})
        else:
            triggers.append(trigger)
    comparable["triggers"] = triggers
    return comparable


def search_monitors(
    search_body,
    admin_user="admin",
    admin_password=None,
    host="https://api.logger.services.gacyberrange.org:443",
):
    """
    Search Alerting monitors via POST /_plugins/_alerting/monitors/_search.

    OpenSearch 2.11 returns 405 for GET /_plugins/_alerting/monitors. Always
    POST the search API with a JSON body.
    """
    try:
        admin_user, admin_password = _os_admin_auth(admin_user, admin_password)
        url = f"{host}/_plugins/_alerting/monitors/_search"
        response = requests.post(
            url,
            auth=HTTPBasicAuth(admin_user, admin_password),
            json=search_body,
            verify=False,
        )
        response.raise_for_status()
        return {
            "success": True,
            "data": response.json(),
            "message": "Monitor search succeeded",
        }
    except Exception as e:
        return {
            "success": False,
            "data": {},
            "message": f"Failed to search monitors: {str(e)[:150]}...",
        }


def ensure_monitor(
    monitor_name,
    monitor_body,
    admin_user="admin",
    admin_password=None,
    host="https://api.logger.services.gacyberrange.org:443",
):
    """
    Ensure an Alerting monitor exists with the given body.

    Lists with POST /_plugins/_alerting/monitors/_search (JSON body). Creates
    with POST /_plugins/_alerting/monitors. Updates with PUT
    /_plugins/_alerting/monitors/<id>. Does not GET /_plugins/_alerting/monitors.
    """
    try:
        admin_user, admin_password = _os_admin_auth(admin_user, admin_password)
        search_result = search_monitors(
            search_body={"query": {"match": {"monitor.name": monitor_name}}},
            admin_user=admin_user,
            admin_password=admin_password,
            host=host,
        )
        if not search_result["success"]:
            return {
                "success": False,
                "updated": False,
                "message": search_result["message"],
            }

        existing_id = None
        existing_body = None
        for hit_id, monitor in _iter_monitor_hits(search_result["data"]):
            if monitor.get("name") == monitor_name:
                existing_id = hit_id
                existing_body = monitor
                break

        desired = dict(monitor_body)
        desired["name"] = monitor_name
        if _comparable_monitor(existing_body) == _comparable_monitor(desired):
            return {
                "success": True,
                "updated": False,
                "message": f"Monitor {monitor_name} already up-to-date",
            }

        auth = HTTPBasicAuth(admin_user, admin_password)
        if existing_id:
            url = f"{host}/_plugins/_alerting/monitors/{existing_id}"
            response = requests.put(url, auth=auth, json=desired, verify=False)
            response.raise_for_status()
            return {
                "success": True,
                "updated": True,
                "message": f"Monitor {monitor_name} updated",
            }

        url = f"{host}/_plugins/_alerting/monitors"
        response = requests.post(url, auth=auth, json=desired, verify=False)
        response.raise_for_status()
        return {
            "success": True,
            "updated": True,
            "message": f"Monitor {monitor_name} created",
        }
    except Exception as e:
        return {
            "success": False,
            "updated": False,
            "message": f"Failed to ensure monitor {monitor_name}: {str(e)[:150]}...",
        }


def ensure_email_destination(
    name="isso-freshness",
    recipients=None,
    email_account_id="",
    admin_user="admin",
    admin_password=None,
    host="https://api.logger.services.gacyberrange.org:443",
):
    """
    Ensure an Alerting email destination for 3.3.4.

    No destination is created until pillar sets email.account_id (the
    OpenSearch SMTP account). Search uses POST .../destinations/_search.
    """
    recipients = [r for r in (recipients or []) if r]
    if not recipients or not email_account_id:
        return {
            "success": True,
            "destination_id": None,
            "message": "email.account_id is unset; To is recorded and no destination is created",
        }
    try:
        admin_user, admin_password = _os_admin_auth(admin_user, admin_password)
        auth = HTTPBasicAuth(admin_user, admin_password)
        search = requests.post(
            f"{host}/_plugins/_alerting/destinations/_search",
            auth=auth,
            json={"query": {"match": {"destination.name": name}}, "size": 20},
            verify=False,
        )
        search.raise_for_status()
        hits = ((search.json().get("hits") or {}).get("hits")) or []
        for hit in hits:
            dest = hit.get("_source") or {}
            if dest.get("name") == name or (dest.get("destination") or {}).get("name") == name:
                return {
                    "success": True,
                    "destination_id": hit.get("_id"),
                    "message": f"Destination {name} already exists",
                }
        body = {
            "name": name,
            "type": "email",
            "email": {
                "email_account_id": email_account_id,
                "recipients": [{"type": "email", "email": addr} for addr in recipients],
            },
        }
        created = requests.post(
            f"{host}/_plugins/_alerting/destinations",
            auth=auth,
            json=body,
            verify=False,
        )
        created.raise_for_status()
        payload = created.json()
        dest_id = payload.get("_id") or payload.get("id")
        return {
            "success": True,
            "destination_id": dest_id,
            "message": f"Destination {name} created",
        }
    except Exception as e:
        return {
            "success": False,
            "destination_id": None,
            "message": f"Failed to ensure destination {name}: {str(e)[:150]}...",
        }
