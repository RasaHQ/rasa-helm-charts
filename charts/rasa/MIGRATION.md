# Upgrading the Rasa Pro chart to 3.0.0

Chart 3.0.0 deploys only the Rasa Pro server and reorganises the values file.
Read this page before you run `helm upgrade` on a 2.x release. For everything
else, see [README.md](README.md).

## Before you start

- **Kubernetes 1.31 or later.** On an older cluster `helm upgrade` refuses to
  run. Upgrade the cluster first, or stay on chart 2.x. The supported Helm
  versions are listed under [Prerequisites](README.md#prerequisites).
- **The action server, Duckling and Rasa Pro Services are no longer in this
  chart.** If you use them, see [What behaves differently](#what-behaves-differently)
  before you upgrade.
- **Plan a short downtime.** Step 6 deletes the Rasa Pro Deployment.

## Steps

Do steps 1 to 5 in your values file and Secrets first. Step 6 is the upgrade
itself.

### 1. Move your `endpoints.yml` settings into `rasa.integrations`

The default image refuses to start when an `endpoints.yml` exists, and reads
these settings from `integrations.yml` instead. The chart no longer renders
`endpoints.yml`. The old `rasa.settings.endpoints` and `endpointsRaw` values are
ignored without an error, so a forgotten `tracker_store` silently falls back to
an in-memory store and you lose conversations on every restart.

| `endpoints.yml` block | Where it goes in 3.0.0 |
|---|---|
| `tracker_store`, `lock_store`, `event_broker`, `timer_store`, `secrets_manager`, `tracing`, `metrics`, `recordings` | `rasa.integrations.<same key>` |
| `models` (remote model server) | `rasa.integrations.rasa_model_server` |
| `model_groups` | `rasa.integrations.model_groups`, and name the orchestrator group in your project's `agent.yml` as `orchestrator.model_group` |
| `action_endpoint` | No equivalent. Move custom actions to `@tool` functions in your project, or to `rasa.integrations.mcp_servers`. |
| `nlg` | No equivalent. Set `metadata: rephrase: true` on the response in `responses.yml`. |
| A raw file in `rasa.settings.endpointsRaw` | Merge it into the file you pass as `rasa.integrationsRaw`. |

`rasa.integrations` replaces the whole `integrations.yml` of your trained
project, so supply the complete file. If you mount your own `endpoints.yml` at
`/app`, remove it. For the full list of accepted keys, see
[integrations.yml](https://mantle.rasa.com/reference/integrations-yml#keys-this-file-does-not-accept).

### 2. Point the licence at your existing Secret key

The licence setting moved from `rasaProLicense` to `rasa.license`, and its
default Secret key is now `RASA_LICENSE`. If your Secret still uses the old key
name, the pod fails with `CreateContainerConfigError`. Either rename the key in
the Secret, or point the chart at the old name:

```yaml
rasa:
  license:
    secretName: rasa-secrets
    secretKey: rasaProLicense   # the key name in your existing Secret
```

### 3. Give the HTTP API a credential

2.x read `authToken` and `jwtSecret` from the `rasa-secrets` Secret by default.
3.0.0 sets no credential by default, so a release that relied on those defaults
upgrades to an API without authentication. To keep the same credentials:

```yaml
rasa:
  authToken:
    secretName: rasa-secrets
    secretKey: authToken
  jwtSecret:
    secretName: rasa-secrets
    secretKey: jwtSecret
```

The API stays on (`rasa.enableApi: true`) and has no credential by default. If
the API is reachable from outside the cluster (an ingress, a non-`ClusterIP`
Service, or `hostNetwork`) and has no credential, the render fails. Inside the
cluster only, you get a warning.

Set `rasa.authToken` or `rasa.jwtSecret`. If something in front of Rasa Pro
already authenticates callers, set `rasa.allowUnauthenticatedApi: true` instead.

### 4. Set `persistence.storageClassName`

Only if `persistence.create` is `true`. The value is now required, because
leaving it empty made the next upgrade fail on the immutable PersistentVolumeClaim.

For an existing claim, use the class it is already bound to:

```console
kubectl get pvc rasa-pro-data-pvc-<namespace> -n <namespace> \
  -o jsonpath='{.spec.storageClassName}'
```

```yaml
persistence:
  create: true
  storageClassName: gp3   # the value the command printed
```

With `persistence.hostPath.enabled: true`, set it to `""`.

### 5. Move models from `/app/models` to `/app/builds`

The default image reads and writes models in `/app/builds`, and the chart's
models volume is now mounted there. Change anything that puts a model at the old
path:

- `initContainers` that download a model
- `extraVolumeMounts` at `/app/models`
- custom images with a model built into `/app/models`

### 6. Delete the Deployment, then upgrade

The Deployment's label selector changed, and Kubernetes does not allow changing
it in place, so `helm upgrade` fails until the old Deployment is gone.

First render the release with your updated values file and check the output:

```console
helm template my-release oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/rasa \
  --version 3.0.0 -f values.yaml -n my-namespace > rendered.yaml
grep -n 'rasa-pro-data-pvc' rendered.yaml
```

If you use persistence, the `grep` must find the claim. If it doesn't, stop:
`helm upgrade` would delete the claim and, with a `Delete` reclaim policy, its
data. Fix `persistence` in your values file first.

Then delete the Deployment and upgrade with the same values file and version.
The 2.x name is `<release>-rasa`, except when the release name already contains
`rasa` (then it is just `<release>`) or you set `fullnameOverride`. Read it from
the release, and delete the one without a `-rasa-pro-services`, `-duckling` or
`-action-server` suffix:

```console
helm get manifest my-release -n my-namespace | grep -A3 '^kind: Deployment$' | grep '^  name:'
kubectl delete deployment my-release-rasa -n my-namespace   # the name printed above
helm upgrade my-release oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/rasa \
  --version 3.0.0 -f values.yaml -n my-namespace
```

Do not add `--cascade=orphan`: the old pods would keep running outside the
release and never be cleaned up. If you cannot afford the downtime, install 3.0.0
as a second release and move traffic over yourself. With persistence, put it in
another namespace: the claim name depends only on the namespace, so two releases
in one namespace would share it. With `persistence.hostPath.enabled`, also give
the second release its own `persistence.hostPath.path` before it starts: both
releases default to `/mnt/data`, and two pods on one node would write the same
directory.

## Update your values

### Deployment settings moved to the top level

`rasa.*` now holds only Rasa's own settings: `port`, `enableApi`, `cors`,
`authToken`, `jwtSecret`, `license`, `integrations`, `telemetry`, `logging`,
`environment`, `debugMode` and `mountDefaultConfigmap`. Everything about the
Kubernetes workload is at the top level:

```yaml
# 2.x                      # 3.0.0
rasa:                      replicaCount: 2
  replicaCount: 2          image:
  image:                     tag: "3.20.0"
    tag: "3.20.0"          rasa:
  port: 5005                 port: 5005
```

### Renamed and removed keys

Old keys are **ignored, not rejected**. A key you forget to move is dropped
without any error, so check your values file against this table.

| 2.x | 3.0.0 |
|---|---|
| `rasa.settings.*` | `rasa.*`, except the five rows below |
| `rasa.settings.mountModelsVolume` | top level: `mountModelsVolume` |
| `rasa.settings.credentials`, `rasa.settings.credentialsRaw` | `rasa.integrations.channels`, and the `channels:` block of the file you pass as `rasa.integrationsRaw`. The shape changes, so convert rather than copy: 2.x `credentials: {rest: {}}` becomes `integrations: {channels: {rest: {enabled: true}}}` (see the README example) |
| `rasa.settings.endpoints`, `rasa.settings.endpointsRaw` | `rasa.integrations`, `rasa.integrationsRaw` (see [step 1](#1-move-your-endpointsyml-settings-into-rasaintegrations)) |
| `rasa.settings.useDefaultArgs: false` | `args: []` |
| `rasa.settings.scheme`, `rasa.settings.ducklingHttpUrl` | removed |
| `rasaProLicense` | `rasa.license` |
| `rasa.image`, `rasa.replicaCount`, `rasa.strategy`, `rasa.resources`, `rasa.autoscaling` | top level: `image`, `replicaCount`, `strategy`, `resources`, `autoscaling` |
| `rasa.service`, `rasa.ingress`, `rasa.persistence`, `rasa.livenessProbe`, `rasa.readinessProbe`, `rasa.lifecycle` | top level |
| `rasa.nodeSelector`, `rasa.tolerations`, `rasa.affinity`, `rasa.topologySpreadConstraints` | top level |
| `rasa.podAnnotations`, `rasa.podSecurityContext`, `rasa.containerSecurityContext`, `rasa.serviceAccount`, `rasa.automountServiceAccountToken`, `rasa.terminationGracePeriodSeconds` | top level |
| `rasa.command`, `rasa.args`, `rasa.envFrom`, `rasa.initContainers` | top level |
| `rasa.args: []` (the 2.x default) | leave `args` unset. In 2.x an empty list meant "generate the arguments"; in 3.0.0 `args: []` means no arguments at all. Keep `args: []` only if you set `rasa.settings.useDefaultArgs: false` (row above) |
| `rasa.overrideEnv` | removed. Add variables with `extraEnv`; the licence and API credentials come from `rasa.license`, `rasa.authToken` and `rasa.jwtSecret`. A non-empty `overrideEnv` fails the render |
| `rasa.additionalArgs`, `rasa.additionalEnv`, `rasa.additionalContainers` | top level: `extraArgs`, `extraEnv`, `extraContainers` |
| `rasa.volumes`, `rasa.volumeMounts` | top level: `extraVolumes`, `extraVolumeMounts` |
| `global.additionalDeploymentLabels` | `global.extraDeploymentLabels` |
| `rasa.enabled` | removed |
| `actionServer`, `duckling`, `rasaProServices` | removed |

`args` has three states: leave it unset to let the chart build the arguments
(plus `extraArgs`), give a list to replace them, or set `[]` for no arguments.

### Don't set a block to `null`

Top-level blocks such as `networkPolicy`, `service` and `persistence` are
required. Setting one to `null` to switch it off fails at install time with
`missing property '<name>'`. Use the block's own switch instead, such as
`networkPolicy.enabled: false` or `persistence.create: false`.

## What behaves differently

| Change | What to do |
|---|---|
| The action server is gone | Move custom actions to `@tool` functions or `rasa.integrations.mcp_servers` before you upgrade (see [step 1](#1-move-your-endpointsyml-settings-into-rasaintegrations)). |
| Duckling is gone, and the chart no longer sets `RASA_DUCKLING_HTTP_URL` | If you run Duckling yourself, set the variable in `extraEnv`. |
| Network policies cover only this release | They used to select every pod in the namespace. With `networkPolicy.enabled`, also set `dnsNamespace`, `egressPorts` and `allowIngressFrom` (see [Network Policies](README.md#network-policies)). |
| `ingress.hosts` is empty by default | Add a host when you enable the ingress, or the render fails. |
| The image tag follows the chart | `image.tag` is empty by default and uses the chart's `appVersion`, so a chart upgrade also upgrades Rasa Pro. Set `image.tag` to pin a version. |
| The default image has no shell | The default image has no `sh`, `bash` or `curl`. Change any probe or lifecycle hook carried over from 2.x that calls them: the [README](README.md#configuring-the-readiness-probe) has Python versions. To keep them unchanged, set `image.tag: "3.23.0"`, the full image. |
| Restricted Pod Security Standard by default | Containers run as non-root, with no privilege escalation and no capabilities. A custom image must declare a numeric non-root `USER`, or it fails with `CreateContainerConfigError`. To opt out, set `containerSecurityContext.runAsNonRoot: false`. |
| No Kubernetes API token in the pod | `automountServiceAccountToken` is `false`. Set it to `true` only for a sidecar that calls the Kubernetes API. |
| The container port follows `rasa.port` | `service.targetPort` is empty by default. Set it only for a different or named port. |
| `rasa.cors` is a plain string | Remove any secret-reference form: it was never read. |
