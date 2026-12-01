# -*- coding: utf-8 -*-
"""
SaltStack state module for the Bindy DNS operator.
"""

__virtualname__ = "bindy"


def __virtual__():
    if "kinetic_bindy.cluster_present" in __salt__:
        return __virtualname__
    return False, "kinetic_bindy execution module is not available"


def _call(fun, comment_prefix, **kwargs):
    ret = {"name": kwargs.get("name"), "result": False, "comment": "", "changes": {}}
    try:
        result = __salt__[fun](**kwargs)
        ret["result"] = result.get("success", False)
        ret["comment"] = result.get("message", "Unknown error")
        if result.get("updated"):
            ret["changes"] = {"updated": True}
    except Exception as exc:
        ret["result"] = False
        ret["comment"] = "{}: {}".format(comment_prefix, str(exc)[:100])
        ret["changes"] = {}
    return ret


def cluster_present(name, namespace, spec):
    """
    Ensure a Bind9Cluster exists.

    spec is the CRD spec. allowQuery and allowTransfer have no operator
    default; omit them and BIND refuses queries and transfers.
    """
    return _call(
        "kinetic_bindy.cluster_present",
        "Failed to ensure Bind9Cluster {}".format(name),
        name=name,
        namespace=namespace,
        spec=spec,
    )


def instance_present(name, namespace, spec):
    """Ensure a Bind9Instance exists. spec.role is required."""
    return _call(
        "kinetic_bindy.instance_present",
        "Failed to ensure Bind9Instance {}".format(name),
        name=name,
        namespace=namespace,
        spec=spec,
    )


def provider_present(name, spec):
    """
    Ensure a cluster-scoped ClusterBind9Provider exists.

    primary.service.spec.type LoadBalancer is how the operator exposes DNS.
    The v0.8.3 CRD does not accept primary.service.type. A MetalLB annotation
    pins the address. Do not also set spec.loadBalancerIP.
    """
    return _call(
        "kinetic_bindy.provider_present",
        "Failed to ensure ClusterBind9Provider {}".format(name),
        name=name,
        spec=spec,
    )
