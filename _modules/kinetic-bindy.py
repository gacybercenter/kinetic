# -*- coding: utf-8 -*-
"""
SaltStack execution module for the Bindy DNS operator.

Creates Bind9Cluster, Bind9Instance, and ClusterBind9Provider the same way
the Keycloak Cluster custom resource is created: CustomObjectsApi, not a
manifest on disk.
"""

import salt.utils.decorators as decorators

try:
    from kubernetes import client, config
    from kubernetes.client.rest import ApiException

    HAS_K8S = True
except ImportError:
    HAS_K8S = False

__virtualname__ = "kinetic_bindy"

GROUP = "bindy.firestoned.io"
VERSION = "v1beta1"


@decorators.memoize
def __virtual__():
    if HAS_K8S:
        return __virtualname__
    return False, "The kubernetes python library is not installed"


def _load_k8s_config():
    try:
        config.load_incluster_config()
    except config.ConfigException:
        config.load_kube_config()


def _spec_matches(desired, current):
    """True when every desired key is already set. Operator-added keys are ignored."""
    if isinstance(desired, dict):
        if not isinstance(current, dict):
            return False
        return all(_spec_matches(value, current.get(key)) for key, value in desired.items())
    if isinstance(desired, list):
        if not isinstance(current, list) or len(desired) != len(current):
            return False
        return all(_spec_matches(item, current[index]) for index, item in enumerate(desired))
    return desired == current


def _present(kind, plural, name, spec, namespace=None):
    """Create or replace one Bindy custom resource. namespace None is cluster-scoped."""
    try:
        if not name:
            return {
                "success": False,
                "updated": False,
                "message": "{} needs a name".format(kind),
            }
        if not isinstance(spec, dict) or not spec:
            return {
                "success": False,
                "updated": False,
                "message": "{} {} needs a spec".format(kind, name),
            }
        _load_k8s_config()
        api = client.CustomObjectsApi()
        body = {
            "apiVersion": "{}/{}".format(GROUP, VERSION),
            "kind": kind,
            "metadata": {"name": name},
            "spec": spec,
        }
        try:
            if namespace:
                existing = api.get_namespaced_custom_object(
                    GROUP, VERSION, namespace, plural, name
                )
            else:
                existing = api.get_cluster_custom_object(GROUP, VERSION, plural, name)
        except ApiException as exc:
            if exc.status != 404:
                return {
                    "success": False,
                    "updated": False,
                    "message": "Looking up {} {} failed: {}".format(
                        kind, name, str(exc)[:200]
                    ),
                }
            existing = None

        if existing is None:
            if namespace:
                body["metadata"]["namespace"] = namespace
                api.create_namespaced_custom_object(
                    GROUP, VERSION, namespace, plural, body
                )
                where = " in {}".format(namespace)
            else:
                api.create_cluster_custom_object(GROUP, VERSION, plural, body)
                where = ""
            return {
                "success": True,
                "updated": True,
                "message": "{} {} created{}".format(kind, name, where),
            }

        if _spec_matches(spec, existing.get("spec") or {}):
            return {
                "success": True,
                "updated": False,
                "message": "{} {} already matches".format(kind, name),
            }

        resource_version = (existing.get("metadata") or {}).get("resourceVersion")
        if resource_version:
            body["metadata"]["resourceVersion"] = resource_version
        if namespace:
            body["metadata"]["namespace"] = namespace
            api.replace_namespaced_custom_object(
                GROUP, VERSION, namespace, plural, name, body
            )
        else:
            api.replace_cluster_custom_object(GROUP, VERSION, plural, name, body)
        return {
            "success": True,
            "updated": True,
            "message": "{} {} updated".format(kind, name),
        }
    except ApiException as exc:
        return {
            "success": False,
            "updated": False,
            "message": "Failed to ensure {} {}: {}".format(kind, name, str(exc)[:200]),
        }
    except Exception as exc:
        return {
            "success": False,
            "updated": False,
            "message": "Failed to ensure {} {}: {}".format(kind, name, str(exc)[:150]),
        }


def cluster_present(name, namespace, spec):
    """Ensure a namespaced Bind9Cluster exists."""
    return _present("Bind9Cluster", "bind9clusters", name, spec, namespace=namespace)


def instance_present(name, namespace, spec):
    """Ensure a namespaced Bind9Instance exists. spec.role is required by the CRD."""
    return _present("Bind9Instance", "bind9instances", name, spec, namespace=namespace)


def provider_present(name, spec):
    """Ensure a cluster-scoped ClusterBind9Provider exists."""
    return _present("ClusterBind9Provider", "clusterbind9providers", name, spec)
