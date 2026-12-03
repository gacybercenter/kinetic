# -*- coding: utf-8 -*-
"""
SaltStack state module for the Bindy DNS operator.

Record states are the types in the Bindy records guide. name is the
Kubernetes object name. record_name is the name inside the zone. labels
have to match the DNSZone recordsFrom selector or the record is never
published. See docs/kinetic-bindy.md.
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


def zone_present(name, namespace, spec):
    """
    Ensure a DNSZone exists.

    soaRecord needs adminEmail, expire, negativeTtl, primaryNs, refresh,
    retry, and serial. recordsFrom selects the records. bind9InstancesFrom
    selects the instances; clusterRef alone does not, and records stay
    NotSelected.
    """
    return _call(
        "kinetic_bindy.zone_present",
        "Failed to ensure DNSZone {}".format(name),
        name=name,
        namespace=namespace,
        spec=spec,
    )


def a_record_present(
    name,
    namespace,
    labels,
    record_name=None,
    ipv4_addresses=None,
    ttl=None,
    annotations=None,
    spec=None,
):
    """Ensure an ARecord exists. ipv4_addresses is the RRset."""
    return _call(
        "kinetic_bindy.a_record_present",
        "Failed to ensure ARecord {}".format(name),
        name=name,
        namespace=namespace,
        labels=labels,
        record_name=record_name,
        ipv4_addresses=ipv4_addresses,
        ttl=ttl,
        annotations=annotations,
        spec=spec,
    )


def aaaa_record_present(
    name,
    namespace,
    labels,
    record_name=None,
    ipv6_addresses=None,
    ttl=None,
    annotations=None,
    spec=None,
):
    """Ensure an AAAARecord exists."""
    return _call(
        "kinetic_bindy.aaaa_record_present",
        "Failed to ensure AAAARecord {}".format(name),
        name=name,
        namespace=namespace,
        labels=labels,
        record_name=record_name,
        ipv6_addresses=ipv6_addresses,
        ttl=ttl,
        annotations=annotations,
        spec=spec,
    )


def cname_record_present(
    name,
    namespace,
    labels,
    record_name=None,
    target=None,
    ttl=None,
    annotations=None,
    spec=None,
):
    """Ensure a CNAMERecord exists. target must be an FQDN ending in a dot."""
    return _call(
        "kinetic_bindy.cname_record_present",
        "Failed to ensure CNAMERecord {}".format(name),
        name=name,
        namespace=namespace,
        labels=labels,
        record_name=record_name,
        target=target,
        ttl=ttl,
        annotations=annotations,
        spec=spec,
    )


def mx_record_present(
    name,
    namespace,
    labels,
    record_name=None,
    mail_server=None,
    priority=None,
    ttl=None,
    annotations=None,
    spec=None,
):
    """Ensure an MXRecord exists. Lower priority is preferred."""
    return _call(
        "kinetic_bindy.mx_record_present",
        "Failed to ensure MXRecord {}".format(name),
        name=name,
        namespace=namespace,
        labels=labels,
        record_name=record_name,
        mail_server=mail_server,
        priority=priority,
        ttl=ttl,
        annotations=annotations,
        spec=spec,
    )


def txt_record_present(
    name,
    namespace,
    labels,
    record_name=None,
    text=None,
    ttl=None,
    annotations=None,
    spec=None,
):
    """Ensure a TXTRecord exists. text may be one string or a list."""
    return _call(
        "kinetic_bindy.txt_record_present",
        "Failed to ensure TXTRecord {}".format(name),
        name=name,
        namespace=namespace,
        labels=labels,
        record_name=record_name,
        text=text,
        ttl=ttl,
        annotations=annotations,
        spec=spec,
    )


def ns_record_present(
    name,
    namespace,
    labels,
    record_name=None,
    nameserver=None,
    ttl=None,
    annotations=None,
    spec=None,
):
    """Ensure an NSRecord exists. One nameserver per object."""
    return _call(
        "kinetic_bindy.ns_record_present",
        "Failed to ensure NSRecord {}".format(name),
        name=name,
        namespace=namespace,
        labels=labels,
        record_name=record_name,
        nameserver=nameserver,
        ttl=ttl,
        annotations=annotations,
        spec=spec,
    )


def srv_record_present(
    name,
    namespace,
    labels,
    record_name=None,
    port=None,
    priority=None,
    weight=None,
    target=None,
    ttl=None,
    annotations=None,
    spec=None,
):
    """Ensure an SRVRecord exists. record_name is _service._proto."""
    return _call(
        "kinetic_bindy.srv_record_present",
        "Failed to ensure SRVRecord {}".format(name),
        name=name,
        namespace=namespace,
        labels=labels,
        record_name=record_name,
        port=port,
        priority=priority,
        weight=weight,
        target=target,
        ttl=ttl,
        annotations=annotations,
        spec=spec,
    )


def caa_record_present(
    name,
    namespace,
    labels,
    record_name=None,
    flags=None,
    tag=None,
    value=None,
    ttl=None,
    annotations=None,
    spec=None,
):
    """Ensure a CAARecord exists. flags is 0 or 128."""
    return _call(
        "kinetic_bindy.caa_record_present",
        "Failed to ensure CAARecord {}".format(name),
        name=name,
        namespace=namespace,
        labels=labels,
        record_name=record_name,
        flags=flags,
        tag=tag,
        value=value,
        ttl=ttl,
        annotations=annotations,
        spec=spec,
    )


def ptr_record_present(
    name,
    namespace,
    labels,
    record_name=None,
    target=None,
    ttl=None,
    annotations=None,
    spec=None,
):
    """Ensure a PTRRecord exists. record_name is the host part of the reverse name."""
    return _call(
        "kinetic_bindy.ptr_record_present",
        "Failed to ensure PTRRecord {}".format(name),
        name=name,
        namespace=namespace,
        labels=labels,
        record_name=record_name,
        target=target,
        ttl=ttl,
        annotations=annotations,
        spec=spec,
    )
