# -*- coding: utf-8 -*-
"""
SaltStack state module for the NVIDIA Run:ai Management API.
"""

__virtualname__ = "runai"


def __virtual__():
    if "kinetic_runai.cluster_register" in __salt__:
        return __virtualname__
    return False, "kinetic_runai execution module is not available"


def cluster_present(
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

    name
        Cluster name. Also the state name.

    runai_url
        Control plane URL, for example https://runai.int.rsc.gacyberrange.org.

    client_id
        Access-key client id.

    client_secret_pillar
        Colon-delimited pillar key holding the access-key secret. Prefer
        this over client_secret so the secret is not rendered into the state.

    domain
        Optional cluster domain sent to POST /api/v1/clusters.

    The cluster UUID is in the comment as uid=<uuid>. Pass that value to
    the cluster Helm chart as cluster.uid.

    Example:
    .. code-block:: yaml

        register_runai_cluster:
          runai.cluster_present:
            - name: rsc
            - runai_url: https://runai.int.rsc.gacyberrange.org
            - client_id: runai-api
            - client_secret_pillar: res-k8s:gpu:runai:api:client_secret
            - domain: runai.int.rsc.gacyberrange.org
    """
    ret = {"name": name, "result": False, "comment": "", "changes": {}}
    try:
        result = __salt__["kinetic_runai.cluster_register"](
            name=name,
            runai_url=runai_url,
            client_id=client_id,
            client_secret=client_secret,
            client_secret_pillar=client_secret_pillar,
            domain=domain,
            version=version,
            verify=verify,
        )
        ret["result"] = result.get("success", False)
        uuid = result.get("uuid") or ""
        ret["comment"] = result.get("message", "Unknown error")
        # uid stays in the comment on a no-op so a later Helm install can
        # read it. changes is only set when this run created the cluster.
        if uuid:
            ret["comment"] += "; uid={}".format(uuid)
        if result.get("updated") and uuid:
            ret["changes"] = {"registered": True, "uuid": uuid}
    except Exception as exc:
        ret["result"] = False
        ret["comment"] = "Failed to register Run:ai cluster {}: {}".format(
            name, str(exc)[:100]
        )
        ret["changes"] = {}
    return ret


def cluster_connect_present(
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
    Wait for the control plane, register the cluster, and write Helm values.

    The written file sets controlPlane.bootstrapToken and cluster.uid. Pass
    values_path to helm as values_files. The bootstrap token is not returned.
    """
    ret = {"name": name, "result": False, "comment": "", "changes": {}}
    try:
        result = __salt__["kinetic_runai.cluster_connect"](
            name=name,
            runai_url=runai_url,
            client_id=client_id,
            version=version,
            client_secret=client_secret,
            client_secret_pillar=client_secret_pillar,
            domain=domain,
            cluster_url=cluster_url,
            values_path=values_path,
            wait_timeout=wait_timeout,
            wait_interval=wait_interval,
            verify=verify,
        )
        ret["result"] = result.get("success", False)
        ret["comment"] = result.get("message", "Unknown error")
        if result.get("values_path"):
            ret["changes"] = {"values_path": result["values_path"]}
        if result.get("uuid"):
            ret["changes"]["uuid"] = result["uuid"]
    except Exception as exc:
        ret["result"] = False
        ret["comment"] = "Failed to connect Run:ai cluster {}: {}".format(
            name, str(exc)[:100]
        )
        ret["changes"] = {}
    return ret
