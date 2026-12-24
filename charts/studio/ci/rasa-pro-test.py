#!/usr/bin/env python3
"""Render tests for the native Rasa Pro workload (rasaPro.*), the secrets it shares with the app, and the Studio image tag.

Run from anywhere: python3 charts/studio/ci/rasa-pro-test.py
Needs `helm` on PATH and PyYAML.
"""
import json
import os
import subprocess
import sys

import yaml

CHART = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
LINT_VALUES = os.path.join(CHART, "ci", "lint-values.yaml")
NAME = "r-studio-rasa-pro"
SELECTOR = {
    "app.kubernetes.io/name": "studio",
    "app.kubernetes.io/instance": "r",
    "app.kubernetes.io/component": "rasa-pro",
}


def render(*set_json, values=(), flags=()):
    cmd = ["helm", "template", "r", CHART, "-n", "studio", "-f", LINT_VALUES,
           "--kube-version", "1.37.0", *flags]
    for f in values:
        cmd += ["-f", f]
    for item in set_json:
        cmd += ["--set-json", item]
    result = subprocess.run(cmd, capture_output=True, text=True)
    docs = [d for d in yaml.safe_load_all(result.stdout) if d] if result.returncode == 0 else []
    return result, docs


def find(docs, kind, name):
    for d in docs:
        if d.get("kind") == kind and d["metadata"]["name"] == name:
            return d
    return None


def env(deployment):
    c = deployment["spec"]["template"]["spec"]["containers"][0]
    return {e["name"]: e for e in c.get("env", [])}


def rasa_deployment(docs):
    d = find(docs, "Deployment", NAME)
    assert d is not None, f"no Deployment named {NAME}"
    return d


def app_deployment(docs):
    d = find(docs, "Deployment", "r-studio-app")
    assert d is not None, "no Deployment named r-studio-app"
    return d


def web_client_config(docs):
    cm = find(docs, "ConfigMap", "studio-web-client-configmap")
    return cm["data"]["windowVariables"]


def test_objects_are_release_scoped():
    r, docs = render("rasaPro.ingress.enabled=true")
    assert r.returncode == 0, r.stderr
    for kind in ("Deployment", "Service", "ServiceAccount", "Ingress"):
        assert find(docs, kind, NAME) is not None, f"no {kind} named {NAME}"
    assert not [d for d in docs if d["metadata"]["name"] == "rasapro"], "object still named rasapro"
    assert rasa_deployment(docs)["spec"]["selector"]["matchLabels"] == SELECTOR


def test_chart_has_no_dependencies():
    with open(os.path.join(CHART, "Chart.yaml")) as f:
        assert yaml.safe_load(f).get("dependencies") is None


def test_command_port_strategy():
    r, docs = render()
    assert r.returncode == 0, r.stderr
    d = rasa_deployment(docs)
    c = d["spec"]["template"]["spec"]["containers"][0]
    assert c["command"] == ["python", "-m", "rasa.combined_builder_service"], c["command"]
    assert c["ports"] == [{"name": "http", "containerPort": 8000, "protocol": "TCP"}], c["ports"]
    assert d["spec"]["strategy"]["type"] == "Recreate"


def studio_images(docs):
    """Images of the app, migration and event ingestion containers."""
    images = {}
    for d in docs:
        if d["kind"] in ("Deployment", "Job") and d["metadata"]["name"] != NAME:
            for c in d["spec"]["template"]["spec"]["containers"]:
                images[f'{d["kind"]}/{d["metadata"]["name"]}'] = c["image"]
    return images


def test_studio_image_tag():
    with open(os.path.join(CHART, "Chart.yaml")) as f:
        app_version = yaml.safe_load(f)["appVersion"]
    repository = "europe-west3-docker.pkg.dev/rasa-releases/studio/studio"
    mode = 'eventIngestion.mode="separate"'
    # The default is the tag that gets the daily security rebuilds. An explicit
    # tag gets no suffix.
    for set_json, tag in (([mode], f"{app_version}-latest"), ([mode, 'tag="2.0.0"'], "2.0.0")):
        r, docs = render(*set_json)
        assert r.returncode == 0, r.stderr
        images = studio_images(docs)
        assert len(images) == 3, images
        assert set(images.values()) == {f"{repository}:{tag}"}, images


def test_no_mcp_exposure():
    r, docs = render()
    assert r.returncode == 0, r.stderr
    svc = find(docs, "Service", NAME)
    assert svc["spec"]["ports"] == [
        {"name": "http", "port": 80, "targetPort": "http", "protocol": "TCP"}], svc["spec"]["ports"]
    assert "MCP_SERVER_HOST" not in env(rasa_deployment(docs))


def test_chart_owned_env():
    r, docs = render()
    assert r.returncode == 0, r.stderr
    d = rasa_deployment(docs)
    e = env(d)
    assert e["RASA_LICENSE"]["valueFrom"]["secretKeyRef"] == {
        "name": "studio-secrets", "key": "RASA_PRO_LICENSE_SECRET_KEY"}
    assert e["OPENAI_API_KEY"]["valueFrom"]["secretKeyRef"] == {
        "name": "studio-secrets", "key": "OPENAI_API_KEY_SECRET_KEY"}
    port = find(docs, "Service", "r-studio-app")["spec"]["ports"][0]["port"]
    assert e["STUDIO_AUTH_URL"]["value"] == f"http://r-studio-app:{port}", e["STUDIO_AUTH_URL"]
    assert "envFrom" not in d["spec"]["template"]["spec"]["containers"][0]
    assert find(docs, "ConfigMap", "shared-environment") is None


def test_user_env_appended():
    r, docs = render('rasaPro.env=[{"name":"FOO","value":"bar"}]')
    assert r.returncode == 0, r.stderr
    names = [e["name"] for e in rasa_deployment(docs)["spec"]["template"]["spec"]["containers"][0]["env"]]
    assert names == ["RASA_LICENSE", "OPENAI_API_KEY", "STUDIO_EVENTS_CLIENT_SECRET",
                     "RASA_MODEL_SERVER_BASE_URL", "CORS_ORIGINS", "STUDIO_AUTH_URL", "STUDIO_TOKEN_ISSUER",
                     "FOO"], names


def test_user_env_overrides_derived_vars():
    for var in ("RASA_MODEL_SERVER_BASE_URL", "CORS_ORIGINS", "STUDIO_AUTH_URL", "STUDIO_TOKEN_ISSUER"):
        r, docs = render('rasaPro.env=[{"name":"%s","value":"https://override"}]' % var)
        assert r.returncode == 0, r.stderr
        entries = [x for x in rasa_deployment(docs)["spec"]["template"]["spec"]["containers"][0]["env"]
                   if x["name"] == var]
        assert entries == [{"name": var, "value": "https://override"}], entries  # one entry, the user's


def test_user_env_collision_fails():
    for var in ("RASA_LICENSE", "OPENAI_API_KEY", "STUDIO_EVENTS_CLIENT_SECRET"):
        r, _ = render('rasaPro.env=[{"name":"%s","value":"x"}]' % var)
        assert r.returncode != 0, f"{var} collision rendered"
        assert var in r.stderr, r.stderr


def test_app_env_collision_fails():
    for var, path in (("STUDIO_ENCRYPTION_KEY", "app.encryptionKey"),
                      ("STUDIO_EVENTS_CLIENT_SECRET", "app.previewEventsSecret")):
        r, _ = render('app.env=[{"name":"%s","value":"x"}]' % var)
        assert r.returncode != 0, f"{var} collision rendered"
        assert var in r.stderr and path in r.stderr, r.stderr


ADMIN = 'app.initialAdmin.email="admin@example.com"'


def secret_ref(deployment, var):
    return env(deployment)[var]["valueFrom"]["secretKeyRef"]


def test_secrets_come_from_studio_secrets():
    r, docs = render(ADMIN)
    assert r.returncode == 0, r.stderr
    assert not [d for d in docs if d["kind"] == "Secret"], "the chart must not render a Secret"
    app = app_deployment(docs)
    for key in ("AUTH_SECRET", "STUDIO_ENCRYPTION_KEY", "STUDIO_EVENTS_CLIENT_SECRET", "INITIAL_ADMIN_PASSWORD"):
        assert secret_ref(app, key) == {"name": "studio-secrets", "key": key}, key
    assert secret_ref(rasa_deployment(docs), "STUDIO_EVENTS_CLIENT_SECRET") == {
        "name": "studio-secrets", "key": "STUDIO_EVENTS_CLIENT_SECRET"}


def test_preview_events_secret_reaches_app_and_rasa_pro():
    r, docs = render('app.previewEventsSecret={"secretName":"mine","secretKey":"PREVIEW"}')
    assert r.returncode == 0, r.stderr
    for d in (app_deployment(docs), rasa_deployment(docs)):
        assert secret_ref(d, "STUDIO_EVENTS_CLIENT_SECRET") == {"name": "mine", "key": "PREVIEW"}


def test_app_host_required():
    r, _ = render('app.ingress.hostName=""', "app.ingress.enabled=false")
    assert r.returncode != 0, "hostless app rendered"
    assert "app.ingress.hostName" in r.stderr and "global.ingressHost" in r.stderr, r.stderr


def test_issuer_and_auth_url_share_the_app_url():
    for extra, scheme in (((), "https"), (('config.connectionType="http"',), "http")):
        r, docs = render('global.ingressHost="studio.example.com"', *extra)
        assert r.returncode == 0, r.stderr
        assert env(app_deployment(docs))["BETTER_AUTH_BASE_URL"]["value"] == f"{scheme}://studio.example.com"
        assert env(rasa_deployment(docs))["STUDIO_TOKEN_ISSUER"]["value"] == \
            f"{scheme}://studio.example.com/api/auth"


def app_env_entries(docs, var):
    return [e for e in app_deployment(docs)["spec"]["template"]["spec"]["containers"][0]["env"]
            if e["name"] == var]


def test_app_reaches_bundled_rasa_pro():
    r, docs = render()
    assert r.returncode == 0, r.stderr
    port = find(docs, "Service", NAME)["spec"]["ports"][0]["port"]
    assert env(app_deployment(docs))["RASA_PRO_URL"]["value"] == f"http://{NAME}:{port}"
    assert not app_env_entries(docs, "MS_API_URL") and not app_env_entries(docs, "COPILOT_API_URL")

    r, docs = render("rasaPro.enabled=false")
    assert r.returncode == 0, r.stderr
    assert not app_env_entries(docs, "RASA_PRO_URL")


def test_app_env_url_replaces_the_chart_url():
    r, docs = render('app.env=[{"name":"RASA_PRO_URL","value":"http://ext"}]')
    assert r.returncode == 0, r.stderr
    assert app_env_entries(docs, "RASA_PRO_URL") == [{"name": "RASA_PRO_URL", "value": "http://ext"}]


def test_old_url_names_do_not_replace_the_chart_url():
    port = None
    for name in ("MS_API_URL", "COPILOT_API_URL"):
        r, docs = render(f'app.env=[{{"name":"{name}","value":"http://ext"}}]')
        assert r.returncode == 0, r.stderr
        port = port or find(docs, "Service", NAME)["spec"]["ports"][0]["port"]
        assert env(app_deployment(docs))["RASA_PRO_URL"]["value"] == f"http://{NAME}:{port}", name


def rasa_pro_flag(docs):
    cfg = web_client_config(docs)
    for old in ("MODEL_SERVICE_ENABLED", "COPILOT_ENABLED", "MS_API_URL", "COPILOT_API_URL"):
        assert old not in cfg, cfg
    assert cfg.count("window.RASA_PRO_ENABLED") == 1, cfg
    return 'window.RASA_PRO_ENABLED = "true"' in cfg


def test_web_client_flag_follows_the_app_url():
    cases = [
        ((), True),
        (("rasaPro.enabled=false",), False),
        (("rasaPro.enabled=false", 'app.env=[{"name":"RASA_PRO_URL","value":"http://ext"}]'), True),
        (("rasaPro.enabled=false", 'app.env=[{"name":"MS_API_URL","value":"http://ext"}]'), False),
        (("rasaPro.enabled=false", 'app.env=[{"name":"COPILOT_API_URL","value":"http://ext/builderservice"}]'), False),
        (('app.env=[{"name":"RASA_PRO_URL","value":""}]',), False),
        (('app.env=[{"name":"MS_API_URL","value":""}]',), True),
        (("rasaPro.enabled=false", 'app.env=[{"name":"RASA_PRO_URL","valueFrom":{"secretKeyRef":{"name":"s","key":"k"}}}]'), True),
        (("rasaPro.enabled=false", 'app.webClient.config={"RASA_PRO_ENABLED":"true"}'), True),
        (('app.webClient.config={"RASA_PRO_ENABLED":"false"}',), False),
    ]
    for values, expected in cases:
        r, docs = render(*values)
        assert r.returncode == 0, r.stderr
        assert rasa_pro_flag(docs) == expected, (values, web_client_config(docs))


def test_public_urls():
    r, docs = render('app.ingress.hostName="studio.example.com"',
                     'rasaPro.ingress.hostName="models.example.com"')
    assert r.returncode == 0, r.stderr
    e = env(rasa_deployment(docs))
    assert e["RASA_MODEL_SERVER_BASE_URL"]["value"] == "https://models.example.com/modelservice"
    assert e["CORS_ORIGINS"]["value"] == "https://studio.example.com"


def test_ingress_off_by_default():
    r, docs = render()
    assert r.returncode == 0, r.stderr
    assert find(docs, "Ingress", NAME) is None, "Rasa Pro ingress rendered by default"


def test_ingress_paths():
    r, docs = render("rasaPro.ingress.enabled=true", 'rasaPro.ingress.hostName="models.example.com"')
    assert r.returncode == 0, r.stderr
    ing = find(docs, "Ingress", NAME)
    paths = ing["spec"]["rules"][0]["http"]["paths"]
    assert {p["path"] for p in paths} == {"/modelservice", "/builderservice"}, paths
    for p in paths:
        assert p["pathType"] == "Prefix"
        assert p["backend"]["service"] == {"name": NAME, "port": {"name": "http"}}, p


def test_persistence_keeps_pvc_name():
    r, docs = render('rasaPro.persistence={"create":true,"storageClassName":"standard"}')
    assert r.returncode == 0, r.stderr
    pvc = find(docs, "PersistentVolumeClaim", "rasa-pro-data-pvc-studio")
    assert pvc is not None, "PVC rasa-pro-data-pvc-studio missing"
    spec = rasa_deployment(docs)["spec"]["template"]["spec"]
    assert {"name": "model-data",
            "persistentVolumeClaim": {"claimName": "rasa-pro-data-pvc-studio"}} in spec["volumes"]
    mounts = spec["containers"][0]["volumeMounts"]
    assert any(m["mountPath"] == "/app/working-data" for m in mounts), mounts


def test_replicas_zero_renders():
    r, docs = render("rasaPro.replicaCount=0")
    assert r.returncode == 0, r.stderr
    assert rasa_deployment(docs)["spec"]["replicas"] == 0


def test_replicas_two_fails():
    # The schema (maximum: 1) rejects the value before any template runs.
    r, _ = render("rasaPro.replicaCount=2")
    assert r.returncode != 0, "replicaCount=2 rendered"
    assert "/rasaPro/replicaCount" in r.stderr and "maximum: got 2, want 1" in r.stderr, r.stderr
    # The template guard is the second line of defence; reach it by skipping the schema.
    r, _ = render("rasaPro.replicaCount=2", flags=("--skip-schema-validation",))
    assert r.returncode != 0, "replicaCount=2 rendered without schema validation"
    assert "rasaPro.replicaCount is 2, must be 0 or 1" in r.stderr, r.stderr


def test_disabled_renders_no_rasa_pro():
    r, docs = render('rasaPro.enabled=false',
                     'app.env=[{"name":"RASA_PRO_URL","value":"http://external-rasa:8000"}]')
    assert r.returncode == 0, r.stderr
    assert not [d for d in docs if d["metadata"]["name"] == NAME], "Rasa Pro objects rendered"
    assert find(docs, "ConfigMap", "shared-environment") is None
    assert rasa_pro_flag(docs), web_client_config(docs)


def test_stale_rasa_key_fails():
    for extra in ("rasaPro.enabled=true", "rasaPro.enabled=false"):
        r, _ = render('rasa={"enabled":true}', extra)
        assert r.returncode != 0, f"stale rasa key rendered ({extra})"
        assert "rasaPro" in r.stderr and "MIGRATION.md" in r.stderr, r.stderr


def test_stale_rasa_null_or_empty_fails():
    for value in ("rasa=null", "rasa={}"):
        r, _ = render(value)
        assert r.returncode != 0, f"{value} rendered"
        assert "rasaPro" in r.stderr and "MIGRATION.md" in r.stderr, r.stderr


def test_unknown_rasa_pro_key_fails_schema():
    r, _ = render("rasaPro.extraEnv=[]")
    assert r.returncode != 0, "unknown rasaPro key rendered"
    assert "/rasaPro" in r.stderr and "extraEnv" in r.stderr, r.stderr


def test_ingress_without_host_fails():
    r, _ = render("rasaPro.ingress.enabled=true", 'rasaPro.ingress.hostName=""')
    assert r.returncode != 0, "hostless Rasa Pro ingress rendered"
    assert "rasaPro.ingress.hostName" in r.stderr and "global.ingressHost" in r.stderr, r.stderr
    assert "no login check" in r.stderr, r.stderr


def test_ingress_host_from_global():
    r, docs = render("rasaPro.ingress.enabled=true", 'rasaPro.ingress.hostName=""',
                     'global.ingressHost="studio.example.com"')
    assert r.returncode == 0, r.stderr
    assert find(docs, "Ingress", NAME)["spec"]["rules"][0]["host"] == "studio.example.com"


def test_ingress_disabled_without_host_renders():
    r, docs = render('rasaPro.ingress.hostName=""', "rasaPro.ingress.enabled=false")
    assert r.returncode == 0, r.stderr
    assert find(docs, "Ingress", NAME) is None


def test_rasa_pro_null_fails_readably():
    r, _ = render("rasaPro=null")
    assert r.returncode != 0, "rasaPro=null rendered"
    assert "rasaPro must be a map" in r.stderr, r.stderr
    assert "nil pointer" not in r.stderr, r.stderr


def pod_spec(docs):
    return rasa_deployment(docs)["spec"]["template"]["spec"]


def test_extra_containers_and_volumes():
    r, docs = render(
        'rasaPro.initContainers=[{"name":"init-x","image":"busybox:1.36"}]',
        'rasaPro.extraContainers=[{"name":"side","image":"busybox:1.36"}]',
        'rasaPro.extraVolumes=[{"name":"scratch","emptyDir":{}}]',
        'rasaPro.extraVolumeMounts=[{"name":"scratch","mountPath":"/scratch"}]',
        'rasaPro.persistence={"create":true,"storageClassName":"gp3"}',
    )
    assert r.returncode == 0, r.stderr
    spec = pod_spec(docs)
    assert [c["name"] for c in spec["initContainers"]] == ["init-x"]
    assert [c["name"] for c in spec["containers"]] == ["rasa-pro", "side"]
    mounts = spec["containers"][0]["volumeMounts"]
    assert [m["name"] for m in mounts] == ["model-data", "scratch"], mounts
    assert [v["name"] for v in spec["volumes"]] == ["model-data", "scratch"]


def wd_mounts(spec):
    return [m for m in spec["containers"][0].get("volumeMounts", [])
            if m["mountPath"] == "/app/working-data"]


def test_default_mounts_emptydir_at_working_data():
    r, docs = render()
    assert r.returncode == 0, r.stderr
    spec = pod_spec(docs)
    assert {"name": "model-data", "emptyDir": {}} in spec["volumes"], spec.get("volumes")
    assert wd_mounts(spec) == [{"name": "model-data", "mountPath": "/app/working-data"}]
    assert not [d for d in docs if d["kind"] == "PersistentVolumeClaim"]


def test_persistence_create_has_no_emptydir():
    r, docs = render('rasaPro.persistence={"create":true,"storageClassName":"standard"}')
    assert r.returncode == 0, r.stderr
    spec = pod_spec(docs)
    assert not [v for v in spec["volumes"] if "emptyDir" in v], spec["volumes"]
    assert [v["name"] for v in spec["volumes"]] == ["model-data"]
    assert "persistentVolumeClaim" in spec["volumes"][0]


def test_emptydir_size_limit():
    r, docs = render('rasaPro.persistence={"emptyDir":{"sizeLimit":"5Gi"}}')
    assert r.returncode == 0, r.stderr
    vol = [v for v in pod_spec(docs)["volumes"] if v["name"] == "model-data"][0]
    assert vol["emptyDir"]["sizeLimit"] == "5Gi", vol


def test_own_mount_at_working_data_skips_emptydir():
    r, docs = render(
        'rasaPro.extraVolumes=[{"name":"own","emptyDir":{}}]',
        'rasaPro.extraVolumeMounts=[{"name":"own","mountPath":"/app/working-data"}]',
    )
    assert r.returncode == 0, r.stderr
    spec = pod_spec(docs)
    assert [v["name"] for v in spec["volumes"]] == ["own"]
    assert [m["name"] for m in wd_mounts(spec)] == ["own"]
    assert "model-data" not in [m["name"] for m in spec["containers"][0]["volumeMounts"]]


def test_skip_rule_without_extra_volumes_omits_volumes_key():
    r, docs = render('rasaPro.extraVolumeMounts=[{"name":"x","mountPath":"/app/working-data"}]')
    assert r.returncode == 0, r.stderr
    assert "volumes" not in pod_spec(docs)


def test_emptydir_ordering():
    r, docs = render(
        'rasaPro.extraVolumes=[{"name":"scratch","emptyDir":{}}]',
        'rasaPro.extraVolumeMounts=[{"name":"scratch","mountPath":"/scratch"}]',
    )
    assert r.returncode == 0, r.stderr
    spec = pod_spec(docs)
    assert [v["name"] for v in spec["volumes"]] == ["model-data", "scratch"]
    assert [m["name"] for m in spec["containers"][0]["volumeMounts"]] == ["model-data", "scratch"]


def test_extra_volumes_with_default_emptydir():
    r, docs = render(
        'rasaPro.extraVolumes=[{"name":"scratch","emptyDir":{}}]',
        'rasaPro.extraVolumeMounts=[{"name":"scratch","mountPath":"/scratch"}]',
    )
    assert r.returncode == 0, r.stderr
    spec = pod_spec(docs)
    assert [v["name"] for v in spec["volumes"]] == ["model-data", "scratch"]
    assert [m["name"] for m in spec["containers"][0]["volumeMounts"]] == ["model-data", "scratch"]


def test_startup_probe():
    r, docs = render()
    assert r.returncode == 0, r.stderr
    c = pod_spec(docs)["containers"][0]
    assert c["startupProbe"]["httpGet"]["path"] == "/modelservice/health"
    assert c["startupProbe"]["failureThreshold"] == 30
    assert c["livenessProbe"]["initialDelaySeconds"] == 0
    assert c["readinessProbe"]["initialDelaySeconds"] == 0


def test_scheduling_falls_back_to_config():
    tol = [{"key": "dedicated", "operator": "Exists"}]
    r, docs = render('config.nodeSelector={"pool":"studio"}', f"config.tolerations={json.dumps(tol)}")
    assert r.returncode == 0, r.stderr
    spec = pod_spec(docs)
    assert spec["nodeSelector"] == {"pool": "studio"}
    assert spec["tolerations"] == tol
    assert "affinity" not in spec


def test_scheduling_rasa_pro_key_wins_whole():
    r, docs = render('config.nodeSelector={"pool":"studio"}', 'rasaPro.nodeSelector={"pool":"gpu"}',
                     'config.tolerations=[{"key":"a","operator":"Exists"}]', "rasaPro.tolerations=[]")
    assert r.returncode == 0, r.stderr
    spec = pod_spec(docs)
    assert spec["nodeSelector"] == {"pool": "gpu"}  # replaced, not merged
    assert spec["tolerations"] == [{"key": "a", "operator": "Exists"}]  # empty rasaPro key falls back


def test_connection_type_changes_pod_env():
    # Inline env is part of the pod template, so a URL change rolls the pod without a checksum.
    def url(*args):
        r, docs = render(*args)
        assert r.returncode == 0, r.stderr
        return env(rasa_deployment(docs))["RASA_MODEL_SERVER_BASE_URL"]["value"]
    assert url('config.connectionType="http"') != url('config.connectionType="https"')


def test_connection_type_defaults_to_https():
    # Browser-facing URLs default to https; in-cluster STUDIO_AUTH_URL stays http.
    for extra, scheme in (((), "https"), (('config.connectionType="http"',), "http")):
        r, docs = render('app.ingress.hostName="studio.example.com"', *extra)
        assert r.returncode == 0, r.stderr
        app = env(find(docs, "Deployment", "r-studio-app"))
        rasa = env(rasa_deployment(docs))
        for name in ("WEB_CLIENT_URL", "BETTER_AUTH_BASE_URL"):
            assert app[name]["value"].startswith(f"{scheme}://"), (name, app[name])
        assert rasa["RASA_MODEL_SERVER_BASE_URL"]["value"].startswith(f"{scheme}://")
        assert f'window.API_ENDPOINT = "{scheme}://' in web_client_config(docs)
        assert rasa["STUDIO_AUTH_URL"]["value"].startswith("http://")


def test_restricted_pss_defaults():
    r, docs = render()
    assert r.returncode == 0, r.stderr
    sc = pod_spec(docs)["containers"][0]["securityContext"]
    assert sc["runAsNonRoot"] is True
    assert sc["allowPrivilegeEscalation"] is False
    assert sc["capabilities"]["drop"] == ["ALL"]
    assert sc["seccompProfile"]["type"] == "RuntimeDefault"


NETPOL = {
    "enabled": True,
    "denyAll": True,
    "nodeCIDR": [{"ipBlock": {"cidr": "10.0.0.0/16"}}],
    "egressPorts": [{"port": 443, "protocol": "TCP"}],
    "allowIngressFrom": [
        {"namespaceSelector": {"matchLabels": {"kubernetes.io/metadata.name": "ingress-nginx"}}}
    ],
}


def netpol_set(*extra):
    return ("networkPolicy=" + json.dumps(NETPOL),) + extra


def matches(selector, labels):
    """Kubernetes LabelSelector semantics: matchLabels AND every matchExpression (empty selects all)."""
    if not all(labels.get(k) == v for k, v in (selector.get("matchLabels") or {}).items()):
        return False
    for e in selector.get("matchExpressions") or []:
        key, op, values = e["key"], e["operator"], e.get("values") or []
        if op == "In" and labels.get(key) not in values:
            return False
        if op == "NotIn" and key in labels and labels[key] in values:
            return False
        if op == "Exists" and key not in labels:
            return False
        if op == "DoesNotExist" and key in labels:
            return False
    return True


def selects(policy, labels):
    return matches(policy["spec"]["podSelector"], labels)


def policy_ports(policy):
    return [p["port"] for rule in policy["spec"].get("ingress", []) for p in rule.get("ports", [])]


def test_netpol_covers_rasa_pro():
    r, docs = render(*netpol_set("rasaPro.ingress.enabled=true"))
    assert r.returncode == 0, r.stderr
    policies = [d for d in docs if d["kind"] == "NetworkPolicy" and selects(d, SELECTOR)]
    names = [d["metadata"]["name"] for d in policies]
    for suffix in ("deny-all", "allow-dns-access", "allow-egress", "kubelet-access", "allow-ingress"):
        assert any(n.endswith("-" + suffix) for n in names), f"no {suffix} selecting rasa-pro: {names}"
    # the studio-wide allow-ingress policy excludes rasa-pro by component; its own policy must open 8000
    for suffix in ("kubelet-access", "allow-ingress"):
        assert any(8000 in policy_ports(d) for d in policies if d["metadata"]["name"].endswith("-" + suffix)), \
            f"no {suffix} policy opens port 8000 to rasa-pro"


def test_netpol_rasa_pro_policies_select_component():
    r, docs = render(*netpol_set("rasaPro.ingress.enabled=true"))
    assert r.returncode == 0, r.stderr
    for suffix in ("rasa-pro-kubelet-access", "rasa-pro-allow-ingress"):
        d = find(docs, "NetworkPolicy", "r-studio-" + suffix)
        assert d is not None, f"no NetworkPolicy r-studio-{suffix}"
        assert d["spec"]["podSelector"]["matchLabels"] == SELECTOR, d["spec"]["podSelector"]


def test_netpol_without_rasa_pro_has_no_dangling_rules():
    r, docs = render(*netpol_set("rasaPro.enabled=false"))
    assert r.returncode == 0, r.stderr
    for d in docs:
        if d["kind"] != "NetworkPolicy":
            continue
        assert 8000 not in policy_ports(d), d["metadata"]["name"]
        assert (d["spec"]["podSelector"].get("matchLabels") or {}).get(
            "app.kubernetes.io/component") != "rasa-pro", d["metadata"]["name"]


APP = {**SELECTOR, "app.kubernetes.io/component": "studio-app"}


def allows(docs, pod, direction, peer, port):
    """True when a NetworkPolicy selecting pod admits traffic with peer on port."""
    key = "from" if direction == "Ingress" else "to"
    for d in docs:
        if d["kind"] != "NetworkPolicy" or not selects(d, pod) or direction not in d["spec"]["policyTypes"]:
            continue
        for rule in d["spec"].get(direction.lower(), []):
            ports = [p["port"] for p in rule.get("ports", [])]
            peers = rule.get(key, [])
            if ports and port not in ports:
                continue
            if not peers or any("namespaceSelector" not in p and "podSelector" in p and matches(
                    p["podSelector"], peer) for p in peers):
                return True
    return False


def test_netpol_app_and_rasa_pro_reach_each_other():
    for extra, app_port in (((), 4000), (("app.service.targetPort=5000",), 5000)):
        r, docs = render(*netpol_set(*extra))
        assert r.returncode == 0, r.stderr
        assert allows(docs, APP, "Egress", SELECTOR, 8000), "app cannot reach rasa-pro:8000"
        assert allows(docs, SELECTOR, "Ingress", APP, 8000), "rasa-pro does not admit the app on 8000"
        assert allows(docs, SELECTOR, "Egress", APP, app_port), f"rasa-pro cannot reach app:{app_port}"
        assert allows(docs, APP, "Ingress", SELECTOR, app_port), f"app does not admit rasa-pro on {app_port}"


def test_netpol_app_rasa_pro_adds_no_ingress_isolation():
    loose = dict(NETPOL, denyAll=False, nodeCIDR=[], allowIngressFrom=[])
    r, docs = render("networkPolicy=" + json.dumps(loose))
    assert r.returncode == 0, r.stderr
    for d in docs:
        if d["kind"] == "NetworkPolicy":
            assert "Ingress" not in d["spec"]["policyTypes"], d["metadata"]["name"]
    assert allows(docs, APP, "Egress", SELECTOR, 8000), "app cannot reach rasa-pro:8000"


def test_netpol_ingress_off_drops_8000_from_allow_ingress():
    r, docs = render(*netpol_set("rasaPro.ingress.enabled=false"))
    assert r.returncode == 0, r.stderr
    allow = [d for d in docs if d["kind"] == "NetworkPolicy"
             and d["metadata"]["name"].endswith("-allow-ingress")]
    assert allow, "studio allow-ingress policy missing"
    for d in allow:
        assert 8000 not in policy_ports(d), d["metadata"]["name"]


def test_app_and_migration_carry_no_unread_variables():
    # Studio reads none of these, so a value set here would look like a setting and do nothing.
    r, docs = render()
    assert r.returncode == 0, r.stderr
    assert not app_env_entries(docs, "API_URL")
    migration = find(docs, "Job", "r-studio-app-migration")
    assert not {"DB_SSL", "DB_REJECT_UNAUTHORIZED"} & set(env(migration))


def test_kafka_client_id_comes_only_from_event_ingestion_env():
    # The chart sets no Kafka variables; a user-supplied KAFKA_CLIENT_ID lands on the consuming Deployment.
    given = json.dumps([{"name": "KAFKA_CLIENT_ID", "value": "studio-prod"}])
    for mode, name in (("colocated", "r-studio-app"), ("separate", "r-studio-app-ingestion")):
        r, docs = render(f'eventIngestion.mode="{mode}"')
        assert r.returncode == 0, r.stderr
        assert "KAFKA_CLIENT_ID" not in env(find(docs, "Deployment", name)), (mode, name)
        r, docs = render(f'eventIngestion.mode="{mode}"', f"eventIngestion.env={given}")
        assert r.returncode == 0, r.stderr
        deployment = find(docs, "Deployment", name)
        entries = [e for e in deployment["spec"]["template"]["spec"]["containers"][0]["env"]
                   if e["name"] == "KAFKA_CLIENT_ID"]
        assert [e["value"] for e in entries] == ["studio-prod"], (mode, name)


def app_env_list(docs):
    return app_deployment(docs)["spec"]["template"]["spec"]["containers"][0].get("env", [])


TELEMETRY = ("STUDIO_TELEMETRY_ENABLED", "STUDIO_USER_ID_TELEMETRY_ENABLED")


def test_telemetry_defaults_on():
    r, docs = render()
    assert r.returncode == 0, r.stderr
    e = env(app_deployment(docs))
    for name in TELEMETRY:
        assert e[name]["value"] == "true", e.get(name)


def test_telemetry_survives_custom_app_env():
    r, docs = render('app.env=[{"name":"MY_VAR","value":"x"}]',
                     'app.telemetry={"enabled":false,"userIdEnabled":false}')
    assert r.returncode == 0, r.stderr
    e = env(app_deployment(docs))
    for name in TELEMETRY:
        assert e[name]["value"] == "false", e.get(name)


def test_telemetry_app_env_entry_wins():
    r, docs = render('app.env=[{"name":"STUDIO_TELEMETRY_ENABLED","value":"false"}]')
    assert r.returncode == 0, r.stderr
    names = [x["name"] for x in app_env_list(docs)]
    assert names.count("STUDIO_TELEMETRY_ENABLED") == 1, names
    e = env(app_deployment(docs))
    assert e["STUDIO_TELEMETRY_ENABLED"]["value"] == "false"
    assert e["STUDIO_USER_ID_TELEMETRY_ENABLED"]["value"] == "true"


def test_telemetry_rejects_non_boolean():
    r, _ = render('app.telemetry={"enabled":"no"}')
    assert r.returncode != 0, "non-boolean app.telemetry.enabled rendered"


if __name__ == "__main__":
    failed = 0
    for name, fn in list(globals().items()):
        if name.startswith("test_") and callable(fn):
            try:
                fn()
                print(f"PASS {name}")
            except Exception as exc:  # noqa: BLE001
                failed += 1
                print(f"FAIL {name}: {str(exc)[:300]}")
    sys.exit(1 if failed else 0)
