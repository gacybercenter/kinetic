# -*- coding: utf-8 -*-
"""
SaltStack execution module for the NVIDIA Run:ai Management API.

Registers a cluster with the control plane and returns the cluster UUID
the cluster Helm chart needs as cluster.uid. Also creates access rules.
"""

import json
import logging
import os
import re
import time

import salt.utils.decorators as decorators

try:
    import requests
    import urllib3

    urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
    HAS_REQUESTS = True
except ImportError:
    HAS_REQUESTS = False

log = logging.getLogger(__name__)

__virtualname__ = "kinetic_runai"


@decorators.memoize
def __virtual__():
    if HAS_REQUESTS:
        return __virtualname__
    return False, "requests is not available"


def _redact(text, secret):
    if not text:
        return ""
    if secret:
        return str(text).replace(secret, "***")
    return str(text)


def _request(method, url, token=None, payload=None, form_data=None, verify=False, timeout=30):
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = "Bearer {}".format(token)
    kwargs = {"headers": headers, "verify": verify, "timeout": timeout}
    if form_data is not None:
        kwargs["data"] = form_data
    elif payload is not None:
        kwargs["json"] = payload
    resp = requests.request(method, url, **kwargs)
    body = None
    if resp.content:
        try:
            body = resp.json()
        except ValueError:
            body = resp.text
    return resp.status_code, body


def get_token(runai_url, client_id, client_secret, verify=False, grant_type=None):
    """
    Obtain a Run:ai API bearer token.

    POST {runai_url}/api/v2/token. An access-key id uses client_credentials.
    A local user such as gcr@run.ai uses the password grant; sending that
    address as client_id returns HTTP 400 Invalid input.
    """
    if not grant_type:
        grant_type = "password" if "@" in (client_id or "") else "client_credentials"
    if grant_type == "password":
        form_data = {
            "grant_type": "password",
            "username": client_id,
            "password": client_secret,
        }
    else:
        form_data = {
            "grant_type": "client_credentials",
            "client_id": client_id,
            "client_secret": client_secret,
        }
    url = "{}/api/v2/token".format(runai_url.rstrip("/"))
    status, body = _request(
        "POST",
        url,
        form_data=form_data,
        verify=verify,
    )
    if status == 200 and isinstance(body, dict) and body.get("access_token"):
        return body["access_token"]
    log.error(
        "Failed to obtain Run:ai API token for client %s (HTTP %s): %s",
        client_id,
        status,
        _redact(body, client_secret)[:200],
    )
    return None


def _cluster_list(runai_url, token, verify=False):
    status, body = _request(
        "GET",
        "{}/api/v1/clusters".format(runai_url.rstrip("/")),
        token=token,
        verify=verify,
    )
    if status != 200 or not isinstance(body, list):
        return None, status, body
    return body, status, body


def cluster_register(
    name,
    runai_url,
    client_id,
    client_secret=None,
    client_secret_pillar=None,
    domain=None,
    version=None,
    verify=False,
):
    """
    Ensure a cluster is registered with the Run:ai control plane.

    POST /api/v1/clusters. If a cluster with this name already exists, its
    UUID is returned and nothing is created. The response field is uuid;
    the cluster Helm chart calls it cluster.uid.

    client_secret_pillar is a colon-delimited pillar key. It wins over
    client_secret so the access-key secret is not rendered into a state.

    Returns:
        dict: success, updated, uuid, message. uuid is empty on failure.
    """
    try:
        if client_secret_pillar:
            resolved = __salt__["pillar.get"](client_secret_pillar, None)
            if not isinstance(resolved, str) or not resolved.strip():
                return {
                    "success": False,
                    "updated": False,
                    "uuid": "",
                    "message": "Run:ai client_secret_pillar {} is missing or empty".format(
                        client_secret_pillar
                    ),
                }
            client_secret = resolved.strip()
        elif isinstance(client_secret, str):
            client_secret = client_secret.strip()
        if not client_secret:
            return {
                "success": False,
                "updated": False,
                "uuid": "",
                "message": "Run:ai cluster {} needs client_secret or client_secret_pillar".format(
                    name
                ),
            }

        token = get_token(runai_url, client_id, client_secret, verify=verify)
        if not token:
            return {
                "success": False,
                "updated": False,
                "uuid": "",
                "message": "Failed to obtain Run:ai API token for client {}".format(
                    client_id
                ),
            }

        clusters, status, body = _cluster_list(runai_url, token, verify=verify)
        if clusters is None:
            return {
                "success": False,
                "updated": False,
                "uuid": "",
                "message": "Listing Run:ai clusters failed with HTTP {}: {}".format(
                    status, _redact(body, client_secret)[:200]
                ),
            }
        for cluster in clusters:
            if isinstance(cluster, dict) and cluster.get("name") == name:
                return {
                    "success": True,
                    "updated": False,
                    "uuid": cluster.get("uuid") or "",
                    "message": "Run:ai cluster {} already registered".format(name),
                }

        payload = {"name": name}
        if domain:
            payload["domain"] = domain
        if version:
            payload["version"] = version
        status, body = _request(
            "POST",
            "{}/api/v1/clusters".format(runai_url.rstrip("/")),
            token=token,
            payload=payload,
            verify=verify,
        )
        if status in (200, 201) and isinstance(body, dict) and body.get("uuid"):
            return {
                "success": True,
                "updated": True,
                "uuid": body["uuid"],
                "message": "Run:ai cluster {} registered".format(name),
            }
        if status == 409:
            clusters, _, _ = _cluster_list(runai_url, token, verify=verify)
            for cluster in clusters or []:
                if isinstance(cluster, dict) and cluster.get("name") == name:
                    return {
                        "success": True,
                        "updated": False,
                        "uuid": cluster.get("uuid") or "",
                        "message": "Run:ai cluster {} already registered".format(name),
                    }
        if isinstance(body, dict):
            detail = json.dumps(body)
        else:
            detail = str(body) if body is not None else ""
        return {
            "success": False,
            "updated": False,
            "uuid": "",
            "message": "Registering Run:ai cluster {} failed with HTTP {}: {}".format(
                name, status, _redact(detail, client_secret)[:200]
            ),
        }
    except Exception as exc:
        return {
            "success": False,
            "updated": False,
            "uuid": "",
            "message": "Failed to register Run:ai cluster {}: {}".format(
                name, _redact(str(exc), client_secret)[:150]
            ),
        }


def _items(body):
    """Unwrap a list, or the list inside a paginated object."""
    if isinstance(body, list):
        return body
    if not isinstance(body, dict):
        return []
    for key in ("accessRules", "rules", "roles", "groups", "items", "data"):
        if isinstance(body.get(key), list):
            return body[key]
    return []


def _list_all(runai_url, path, token, verify=False):
    """GET a collection. Follow offset pages when the server reports a total."""
    base = "{}/{}".format(runai_url.rstrip("/"), path.lstrip("/"))
    status, body = _request("GET", base, token=token, verify=verify)
    if status != 200:
        return None, status, body
    items = _items(body)
    total = body.get("total") if isinstance(body, dict) else None
    if not isinstance(total, int) or total <= len(items):
        return items, status, body
    offset = len(items)
    while offset < total and offset < 5000:
        status, page = _request(
            "GET",
            "{}?limit=100&offset={}".format(base, offset),
            token=token,
            verify=verify,
        )
        if status != 200:
            return None, status, page
        chunk = _items(page)
        if not chunk:
            break
        items.extend(chunk)
        offset += len(chunk)
    return items, 200, body


def _role_labels(role):
    labels = []
    for key in ("name", "displayName", "roleName", "title"):
        value = role.get(key)
        if isinstance(value, str) and value.strip():
            labels.append(value.strip())
    return labels


def _find_role(roles, role_name):
    """Match a role by its API name. The default admin name also matches aliases."""
    wanted = (role_name or "").strip().lower()
    aliases = (
        "system administrator",
        "system-administrator",
        "system admin",
        "system-admin",
        "administrator",
        "admin",
    )
    for role in roles:
        if not isinstance(role, dict) or role.get("id") is None:
            continue
        labels = [label.lower() for label in _role_labels(role)]
        if wanted and wanted in labels:
            return role
    if wanted in aliases:
        for alias in aliases:
            for role in roles:
                if not isinstance(role, dict) or role.get("id") is None:
                    continue
                if alias in [label.lower() for label in _role_labels(role)]:
                    return role
    return None


def _rule_matches(rule, subject_type, subject_id, role_id, scope_type, scope_id):
    if not isinstance(rule, dict):
        return False
    subject = rule.get("subject") if isinstance(rule.get("subject"), dict) else {}
    scope = rule.get("scope") if isinstance(rule.get("scope"), dict) else {}
    role = rule.get("role") if isinstance(rule.get("role"), dict) else {}
    found_type = str(rule.get("subjectType") or subject.get("type") or "").lower()
    found_id = str(rule.get("subjectId") or subject.get("id") or subject.get("name") or "")
    found_role = rule.get("roleId")
    if found_role is None:
        found_role = role.get("id")
    found_scope = str(rule.get("scopeType") or scope.get("type") or "").lower()
    found_scope_id = str(
        rule.get("scopeId") or scope.get("id") or rule.get("clusterId") or ""
    )
    return (
        found_type == subject_type
        and found_id == str(subject_id)
        and str(found_role) == str(role_id)
        and (not found_scope or found_scope == scope_type)
        and found_scope_id == str(scope_id)
    )


def access_rule_present(
    group,
    runai_url,
    client_id,
    cluster_name,
    client_secret=None,
    client_secret_pillar=None,
    role_name="System administrator",
    role_id=None,
    scope_type="cluster",
    scope_id=None,
    subject_type="group",
    verify=False,
):
    """
    Ensure an access rule grants a role to an SSO group.

    Defaults to System administrator for the group ``admins``, scoped to the
    named cluster. POST /api/v1/authorization/access-rules. The role id is
    looked up; it is not hardcoded. An existing rule with the same subject,
    role, and scope is left alone.

    subject_id is the SSO group name as it appears in the IdP claim. Run:ai
    does not require the group to exist as a local object first.
    """
    try:
        if client_secret_pillar:
            resolved = __salt__["pillar.get"](client_secret_pillar, None)
            if not isinstance(resolved, str) or not resolved.strip():
                return {
                    "success": False,
                    "updated": False,
                    "message": "Run:ai client_secret_pillar {} is missing or empty".format(
                        client_secret_pillar
                    ),
                }
            client_secret = resolved.strip()
        elif isinstance(client_secret, str):
            client_secret = client_secret.strip()
        if not client_secret:
            return {
                "success": False,
                "updated": False,
                "message": "Run:ai access rule needs client_secret or client_secret_pillar",
            }
        if not group:
            return {
                "success": False,
                "updated": False,
                "message": "Run:ai access rule needs an SSO group name",
            }

        token = get_token(runai_url, client_id, client_secret, verify=verify)
        if not token:
            return {
                "success": False,
                "updated": False,
                "message": "Failed to obtain Run:ai API token for client {}".format(
                    client_id
                ),
            }

        if not role_id:
            roles, status, body = _list_all(
                runai_url, "/api/v1/authorization/roles", token, verify=verify
            )
            if roles is None:
                return {
                    "success": False,
                    "updated": False,
                    "message": "Listing Run:ai roles failed with HTTP {}: {}".format(
                        status, _redact(body, client_secret)[:200]
                    ),
                }
            role = _find_role(roles, role_name)
            if not role:
                found = []
                for item in roles:
                    found.extend(_role_labels(item)[:1])
                return {
                    "success": False,
                    "updated": False,
                    "message": "Run:ai role {} was not found. Roles: {}".format(
                        role_name, ", ".join(found[:12]) or "none"
                    ),
                }
            role_id = role["id"]

        resolved_scope = scope_id
        if scope_type == "cluster" and not resolved_scope:
            clusters, status, body = _cluster_list(runai_url, token, verify=verify)
            if clusters is None:
                return {
                    "success": False,
                    "updated": False,
                    "message": "Listing Run:ai clusters failed with HTTP {}: {}".format(
                        status, _redact(body, client_secret)[:200]
                    ),
                }
            for cluster in clusters:
                if isinstance(cluster, dict) and cluster.get("name") == cluster_name:
                    resolved_scope = cluster.get("uuid") or ""
                    break
            if not resolved_scope:
                return {
                    "success": False,
                    "updated": False,
                    "message": "Run:ai cluster {} is not registered, so the access rule has no scope".format(
                        cluster_name
                    ),
                }
        if not resolved_scope:
            return {
                "success": False,
                "updated": False,
                "message": "Run:ai access rule needs scope_id for scope {}".format(
                    scope_type
                ),
            }

        rules, status, body = _list_all(
            runai_url, "/api/v1/authorization/access-rules", token, verify=verify
        )
        if rules is None:
            return {
                "success": False,
                "updated": False,
                "message": "Listing Run:ai access rules failed with HTTP {}: {}".format(
                    status, _redact(body, client_secret)[:200]
                ),
            }
        for rule in rules:
            if _rule_matches(
                rule, subject_type, group, role_id, scope_type, resolved_scope
            ):
                return {
                    "success": True,
                    "updated": False,
                    "message": "Run:ai access rule already grants role {} to {} {}".format(
                        role_id, subject_type, group
                    ),
                }

        payload = {
            "subjectType": subject_type,
            "subjectId": group,
            "roleId": role_id,
            "scopeType": scope_type,
            "scopeId": resolved_scope,
        }
        if scope_type == "cluster":
            payload["clusterId"] = resolved_scope
        status, body = _request(
            "POST",
            "{}/api/v1/authorization/access-rules".format(runai_url.rstrip("/")),
            token=token,
            payload=payload,
            verify=verify,
        )
        # Older builds reject clusterId. Newer ones require it. Retry once.
        if status == 400 and isinstance(body, dict):
            detail = json.dumps(body).lower()
            if "clusterid" in detail and "clusterId" in payload:
                payload.pop("clusterId")
                status, body = _request(
                    "POST",
                    "{}/api/v1/authorization/access-rules".format(runai_url.rstrip("/")),
                    token=token,
                    payload=payload,
                    verify=verify,
                )
            elif "clusterid" in detail:
                payload["clusterId"] = resolved_scope
                status, body = _request(
                    "POST",
                    "{}/api/v1/authorization/access-rules".format(runai_url.rstrip("/")),
                    token=token,
                    payload=payload,
                    verify=verify,
                )
        if status in (200, 201, 204, 409):
            return {
                "success": True,
                "updated": status != 409,
                "message": "Run:ai access rule grants role {} to {} {} on {} {}".format(
                    role_id, subject_type, group, scope_type, resolved_scope
                ),
            }
        if isinstance(body, dict):
            detail = json.dumps(body)
        else:
            detail = str(body) if body is not None else ""
        return {
            "success": False,
            "updated": False,
            "message": "Creating Run:ai access rule for {} failed with HTTP {}: {}".format(
                group, status, _redact(detail, client_secret)[:200]
            ),
        }
    except Exception as exc:
        return {
            "success": False,
            "updated": False,
            "message": "Failed to ensure Run:ai access rule for {}: {}".format(
                group, _redact(str(exc), client_secret)[:150]
            ),
        }


def wait_api(runai_url, timeout=900, interval=15, verify=False):
    """Wait until the control plane API answers, not until a cluster connects."""
    deadline = time.time() + timeout
    url = "{}/api/v1/clusters".format(runai_url.rstrip("/"))
    last = "no response"
    while time.time() < deadline:
        try:
            status, body = _request("GET", url, verify=verify, timeout=10)
        except Exception as exc:
            last = str(exc)
            time.sleep(interval)
            continue
        if status not in (502, 503, 504):
            return {"success": True, "message": "Run:ai API answered HTTP {}".format(status)}
        last = "HTTP {}".format(status)
        if body:
            last = "{} {}".format(last, str(body)[:80])
        time.sleep(interval)
    return {
        "success": False,
        "message": "Run:ai API at {} did not answer within {}s: {}".format(
            runai_url, timeout, last[:150]
        ),
    }


def _helm_set(text, key):
    """Return one --set value from the control plane's helm install command."""
    if not text:
        return None
    command = text.replace("\\\n", " ").replace("\\n", " ").replace("\n", " ")
    match = re.search(
        r"--set(?:-string)?\s+{}=('[^']*'|\"[^\"]*\"|\S+)".format(re.escape(key)),
        command,
    )
    if not match:
        return None
    return match.group(1).strip("'\"")


def _install_info(runai_url, token, uuid, version, cluster_url=None, verify=False):
    params = {"version": version}
    if cluster_url:
        params["remoteClusterUrl"] = cluster_url
    query = "&".join("{}={}".format(key, value) for key, value in params.items())
    status, body = _request(
        "GET",
        "{}/api/v1/clusters/{}/cluster-install-info?{}".format(
            runai_url.rstrip("/"), uuid, query
        ),
        token=token,
        verify=verify,
    )
    return status, body


def cluster_connect(
    name,
    runai_url,
    client_id,
    version,
    client_secret=None,
    client_secret_pillar=None,
    domain=None,
    cluster_url=None,
    values_path="/var/cache/kinetic/runai-cluster-connect.yaml",
    wait_timeout=900,
    wait_interval=15,
    verify=False,
):
    """
    Wait for the control plane API, register the cluster, and write the
    Helm values the cluster chart needs to connect.

    The bootstrap token expires about two hours after this call. It is
    written to values_path and is not returned, so it does not land in the
    Salt job return.
    """
    try:
        if not version:
            return {
                "success": False,
                "uuid": "",
                "values_path": "",
                "message": "cluster chart version is required to request a bootstrap token",
            }
        ready = wait_api(
            runai_url, timeout=wait_timeout, interval=wait_interval, verify=verify
        )
        if not ready["success"]:
            return {
                "success": False,
                "uuid": "",
                "values_path": "",
                "message": ready["message"],
            }
        registered = cluster_register(
            name,
            runai_url,
            client_id,
            client_secret=client_secret,
            client_secret_pillar=client_secret_pillar,
            domain=domain,
            version=version,
            verify=verify,
        )
        if not registered.get("success") or not registered.get("uuid"):
            return {
                "success": False,
                "uuid": "",
                "values_path": "",
                "message": registered.get("message", "cluster registration failed"),
            }
        secret = client_secret
        if client_secret_pillar:
            secret = __salt__["pillar.get"](client_secret_pillar, None)
        token = get_token(runai_url, client_id, secret, verify=verify)
        if not token:
            return {
                "success": False,
                "uuid": registered["uuid"],
                "values_path": "",
                "message": "Failed to obtain Run:ai API token after registration",
            }
        status, body = _install_info(
            runai_url,
            token,
            registered["uuid"],
            version,
            cluster_url=cluster_url,
            verify=verify,
        )
        # 2.26 returns the helm command and no bootstrapToken field.
        # 3.0 adds bootstrapToken. Either one is enough. Do not log the body:
        # installationStr contains the token.
        install_cmd = body.get("installationStr") if isinstance(body, dict) else ""
        bootstrap = None
        client_secret_value = None
        if isinstance(body, dict):
            bootstrap = body.get("bootstrapToken") or _helm_set(
                install_cmd, "controlPlane.bootstrapToken"
            )
            client_secret_value = body.get("clientSecret") or _helm_set(
                install_cmd, "controlPlane.clientSecret"
            )
        if status != 200 or not (bootstrap or client_secret_value):
            return {
                "success": False,
                "uuid": registered["uuid"],
                "values_path": "",
                "message": (
                    "Run:ai install-info for {} returned HTTP {} without a "
                    "bootstrap token or client secret"
                ).format(registered["uuid"], status),
            }
        control_plane = {}
        if bootstrap:
            control_plane["bootstrapToken"] = bootstrap
        if client_secret_value:
            control_plane["clientSecret"] = client_secret_value
        if runai_url:
            control_plane["url"] = runai_url.rstrip("/")
        cluster = {"uid": registered["uuid"]}
        if cluster_url:
            cluster["url"] = cluster_url
        values = {
            "controlPlane": control_plane,
            "cluster": cluster,
            "global": {"controlPlane": dict(control_plane), "cluster": dict(cluster)},
        }
        import yaml

        directory = os.path.dirname(values_path)
        if directory:
            os.makedirs(directory, mode=0o700, exist_ok=True)
        with open(values_path, "w", encoding="utf-8") as handle:
            yaml.safe_dump(values, handle, default_flow_style=False)
        os.chmod(values_path, 0o600)
        return {
            "success": True,
            "uuid": registered["uuid"],
            "values_path": values_path,
            "message": "Run:ai cluster {} registered; uid={}".format(
                name, registered["uuid"]
            ),
        }
    except Exception as exc:
        return {
            "success": False,
            "uuid": "",
            "values_path": "",
            "message": "Failed to connect Run:ai cluster {}: {}".format(name, str(exc)[:150]),
        }
