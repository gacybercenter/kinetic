# -*- coding: utf-8 -*-
"""
SaltStack execution module for the Bindy DNS operator.

Creates Bind9Cluster, Bind9Instance, ClusterBind9Provider, and DNS records
the same way the Keycloak Cluster custom resource is created:
CustomObjectsApi, not a manifest on disk.

Record functions follow https://bindy.firestoned.io/guide/records-guide/.
Field names are the v0.8.3 CRD, which the install formula pins. A DNSZone
finds records by label selector, so every record needs labels.
"""

import json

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


class _BadArg(Exception):
    """Caller passed a value the CRD will not accept."""


def _as_dict(value, field):
    """A dict, or a JSON object string from the CLI."""
    if value is None:
        return {}
    if isinstance(value, dict):
        return value
    if isinstance(value, str) and value.strip().startswith("{"):
        try:
            parsed = json.loads(value)
        except ValueError as exc:
            raise _BadArg("{} is not valid JSON".format(field)) from exc
        if isinstance(parsed, dict):
            return parsed
    raise _BadArg("{} must be a dict".format(field))


def _as_int(value, field):
    """An int, or a digit string from the CLI. None stays omitted."""
    if value is None:
        return None
    if isinstance(value, bool) or not isinstance(value, int):
        if isinstance(value, str) and value.strip().lstrip("-").isdigit():
            return int(value.strip())
        raise _BadArg("{} must be an integer".format(field))
    return value


def _as_str_list(value, field, split_commas=False):
    """A list of strings. A bare string is one entry; a JSON array is a list."""
    if value is None:
        return None
    if isinstance(value, str):
        text = value.strip()
        if not text:
            return []
        if text.startswith("["):
            try:
                value = json.loads(text)
            except ValueError as exc:
                raise _BadArg("{} is not valid JSON".format(field)) from exc
        elif split_commas and "," in text:
            value = [item.strip() for item in text.split(",")]
        else:
            value = [text]
    if not isinstance(value, list) or any(
        not isinstance(item, str) or not item.strip() for item in value
    ):
        raise _BadArg("{} must be a list of strings".format(field))
    return [item.strip() for item in value]


def _operator_labels(labels):
    """Labels the operator writes. A replace must not drop them."""
    return {
        key: value
        for key, value in (labels or {}).items()
        if key.startswith("bindy.firestoned.io/")
    }


def _user_labels(labels):
    return {
        key: value
        for key, value in (labels or {}).items()
        if not key.startswith("bindy.firestoned.io/")
    }


def _labels_match(desired, current):
    """User labels are the zone selector. A removed label has to go away."""
    if not desired:
        return True
    return _user_labels(current) == desired


def _annotations_match(desired, current):
    if not desired:
        return True
    current = current or {}
    return all(current.get(key) == value for key, value in desired.items())


def _present(kind, plural, name, spec, namespace=None, labels=None, annotations=None):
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
        if labels:
            body["metadata"]["labels"] = dict(labels)
        if annotations:
            body["metadata"]["annotations"] = dict(annotations)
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

        current_meta = existing.get("metadata") or {}
        if labels:
            # replace sends the whole object. Keep operator labels or they go.
            kept = _operator_labels(current_meta.get("labels"))
            kept.update(labels)
            body["metadata"]["labels"] = kept
        elif current_meta.get("labels"):
            body["metadata"]["labels"] = current_meta.get("labels")
        if annotations:
            kept = dict(current_meta.get("annotations") or {})
            kept.update(annotations)
            body["metadata"]["annotations"] = kept
        elif current_meta.get("annotations"):
            body["metadata"]["annotations"] = current_meta.get("annotations")

        if _spec_matches(spec, existing.get("spec") or {}) and _labels_match(
            labels, current_meta.get("labels")
        ) and _annotations_match(annotations, current_meta.get("annotations")):
            return {
                "success": True,
                "updated": False,
                "message": "{} {} already matches".format(kind, name),
            }

        resource_version = current_meta.get("resourceVersion")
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


def zone_present(name, namespace, spec):
    """
    Ensure a namespaced DNSZone exists.

    spec.soaRecord needs adminEmail, expire, negativeTtl, primaryNs, refresh,
    retry, and serial. Omit any of those and the apiserver rejects the object.
    clusterRef names the Bind9Cluster or ClusterBind9Provider. v0.8.3 does not
    serve the zone from that field: bind9InstancesFrom selects the instances.
    Without it the zone never sets status.zoneRef, and records stay NotSelected.
    recordsFrom is the label selector that finds records for this zone.
    """
    return _present("DNSZone", "dnszones", name, spec, namespace=namespace)


def _record(kind, plural, name, namespace, labels, fields, required, annotations=None, spec=None):
    """Build one record spec and ensure the CR. fields with None are omitted."""
    try:
        labels = _as_dict(labels, "labels")
        annotations = _as_dict(annotations, "annotations")
        if spec is not None and not isinstance(spec, dict):
            spec = _as_dict(spec, "spec")
    except _BadArg as exc:
        return {"success": False, "updated": False, "message": str(exc)}
    if not namespace:
        return {
            "success": False,
            "updated": False,
            "message": "{} {} needs a namespace".format(kind, name),
        }
    if not labels:
        return {
            "success": False,
            "updated": False,
            "message": (
                "{} {} needs labels. A DNSZone only picks up records its "
                "recordsFrom selector matches."
            ).format(kind, name),
        }
    built = {key: value for key, value in fields.items() if value is not None}
    if spec:
        built.update(spec)
    missing = [
        key
        for key in required
        if built.get(key) is None or built.get(key) == "" or built.get(key) == []
    ]
    if missing:
        return {
            "success": False,
            "updated": False,
            "message": "{} {} needs {}".format(kind, name, ", ".join(missing)),
        }
    return _present(
        kind,
        plural,
        name,
        built,
        namespace=namespace,
        labels=labels,
        annotations=annotations or None,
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
    """
    Ensure an ARecord exists. ipv4Addresses is an RRset, not one address.

    name is the Kubernetes object name. record_name is the name inside the
    zone; "@" is the apex. labels must match the DNSZone recordsFrom selector
    or the zone never sees the record. A single address string is accepted.

    CLI Example:
        salt '*' kinetic_bindy.a_record_present www-example bindy-system '{"zone": "example.com"}' record_name=www ipv4_addresses='["192.0.2.1"]'
    """
    try:
        fields = {
            "name": record_name,
            "ipv4Addresses": _as_str_list(ipv4_addresses, "ipv4_addresses", True),
            "ttl": _as_int(ttl, "ttl"),
        }
    except _BadArg as exc:
        return {"success": False, "updated": False, "message": str(exc)}
    return _record(
        "ARecord",
        "arecords",
        name,
        namespace,
        labels,
        fields,
        ("name", "ipv4Addresses"),
        annotations,
        spec,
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
    """
    Ensure an AAAARecord exists.

    CLI Example:
        salt '*' kinetic_bindy.aaaa_record_present www-example-v6 bindy-system '{"zone": "example.com"}' record_name=www ipv6_addresses='["2001:db8::1"]'
    """
    try:
        fields = {
            "name": record_name,
            "ipv6Addresses": _as_str_list(ipv6_addresses, "ipv6_addresses", True),
            "ttl": _as_int(ttl, "ttl"),
        }
    except _BadArg as exc:
        return {"success": False, "updated": False, "message": str(exc)}
    return _record(
        "AAAARecord",
        "aaaarecords",
        name,
        namespace,
        labels,
        fields,
        ("name", "ipv6Addresses"),
        annotations,
        spec,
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
    """
    Ensure a CNAMERecord exists. target is an FQDN and must end with a dot.

    A CNAME cannot be the zone apex, and no other record may share its name.

    CLI Example:
        salt '*' kinetic_bindy.cname_record_present blog-example bindy-system '{"zone": "example.com"}' record_name=blog target=www.example.com.
    """
    try:
        fields = {
            "name": record_name,
            "target": target,
            "ttl": _as_int(ttl, "ttl"),
        }
    except _BadArg as exc:
        return {"success": False, "updated": False, "message": str(exc)}
    return _record(
        "CNAMERecord",
        "cnamerecords",
        name,
        namespace,
        labels,
        fields,
        ("name", "target"),
        annotations,
        spec,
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
    """
    Ensure an MXRecord exists.

    Lower priority is preferred. mail_server is an FQDN and must end with a dot.

    CLI Example:
        salt '*' kinetic_bindy.mx_record_present mail-example bindy-system '{"zone": "example.com"}' record_name=@ mail_server=mail.example.com. priority=10
    """
    try:
        fields = {
            "name": record_name,
            "mailServer": mail_server,
            "priority": _as_int(priority, "priority"),
            "ttl": _as_int(ttl, "ttl"),
        }
    except _BadArg as exc:
        return {"success": False, "updated": False, "message": str(exc)}
    return _record(
        "MXRecord",
        "mxrecords",
        name,
        namespace,
        labels,
        fields,
        ("name", "mailServer", "priority"),
        annotations,
        spec,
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
    """
    Ensure a TXTRecord exists.

    The v0.8.3 CRD wants spec.text as a list. A single string is wrapped.
    One object is one RRset; a second string at the same DNS name needs its
    own TXTRecord.

    CLI Example:
        salt '*' kinetic_bindy.txt_record_present spf-example bindy-system '{"zone": "example.com"}' record_name=@ text='v=spf1 mx ~all'
    """
    try:
        fields = {
            "name": record_name,
            "text": _as_str_list(text, "text"),
            "ttl": _as_int(ttl, "ttl"),
        }
    except _BadArg as exc:
        return {"success": False, "updated": False, "message": str(exc)}
    return _record(
        "TXTRecord",
        "txtrecords",
        name,
        namespace,
        labels,
        fields,
        ("name", "text"),
        annotations,
        spec,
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
    """
    Ensure an NSRecord exists. nameserver is an FQDN and must end with a dot.

    One nameserver per object. Delegate with at least two. "@" is the apex.

    CLI Example:
        salt '*' kinetic_bindy.ns_record_present dev-ns1 bindy-system '{"zone": "example.com"}' record_name=dev nameserver=ns1.hosting-provider.com.
    """
    try:
        fields = {
            "name": record_name,
            "nameserver": nameserver,
            "ttl": _as_int(ttl, "ttl"),
        }
    except _BadArg as exc:
        return {"success": False, "updated": False, "message": str(exc)}
    return _record(
        "NSRecord",
        "nsrecords",
        name,
        namespace,
        labels,
        fields,
        ("name", "nameserver"),
        annotations,
        spec,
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
    """
    Ensure an SRVRecord exists.

    record_name is _service._proto. target is an FQDN and must end with a dot.
    Lower priority is preferred. weight is relative within one priority.

    CLI Example:
        salt '*' kinetic_bindy.srv_record_present sip-example bindy-system '{"zone": "example.com"}' record_name=_sip._tcp port=5060 priority=10 weight=20 target=sip.example.com.
    """
    try:
        fields = {
            "name": record_name,
            "port": _as_int(port, "port"),
            "priority": _as_int(priority, "priority"),
            "weight": _as_int(weight, "weight"),
            "target": target,
            "ttl": _as_int(ttl, "ttl"),
        }
    except _BadArg as exc:
        return {"success": False, "updated": False, "message": str(exc)}
    return _record(
        "SRVRecord",
        "srvrecords",
        name,
        namespace,
        labels,
        fields,
        ("name", "port", "priority", "target", "weight"),
        annotations,
        spec,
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
    """
    Ensure a CAARecord exists.

    flags is 0 or 128. tag is issue, issuewild, or iodef. value is the
    property; iodef is a mailto: or https: URI.

    CLI Example:
        salt '*' kinetic_bindy.caa_record_present caa-example bindy-system '{"zone": "example.com"}' record_name=@ flags=0 tag=issue value=letsencrypt.org
    """
    try:
        fields = {
            "name": record_name,
            "flags": _as_int(flags, "flags"),
            "tag": tag,
            "value": value,
            "ttl": _as_int(ttl, "ttl"),
        }
    except _BadArg as exc:
        return {"success": False, "updated": False, "message": str(exc)}
    return _record(
        "CAARecord",
        "caarecords",
        name,
        namespace,
        labels,
        fields,
        ("flags", "name", "tag", "value"),
        annotations,
        spec,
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
    """
    Ensure a PTRRecord exists.

    record_name is the host part inside the reverse zone, not the whole
    in-addr.arpa name. target is an FQDN and must end with a dot.

    CLI Example:
        salt '*' kinetic_bindy.ptr_record_present ptr-10 bindy-system '{"zone": "2.0.192.in-addr.arpa"}' record_name=1 target=www.example.com.
    """
    try:
        fields = {
            "name": record_name,
            "target": target,
            "ttl": _as_int(ttl, "ttl"),
        }
    except _BadArg as exc:
        return {"success": False, "updated": False, "message": str(exc)}
    return _record(
        "PTRRecord",
        "ptrrecords",
        name,
        namespace,
        labels,
        fields,
        ("name", "target"),
        annotations,
        spec,
    )
