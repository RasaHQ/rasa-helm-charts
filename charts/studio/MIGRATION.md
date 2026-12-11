# Migration guide — Rasa Studio Helm chart

Upgrade notes for breaking chart releases. For everything else see
[README.md](README.md).

## Upgrading to 3.0.0

Chart 3.0.0 is a hard break. It collapses the three-Deployment topology
(`backend`, `web-client`, `event-ingestion`) into a single `app` Deployment
running the unified `studio` image, replaces bundled Keycloak with Better Auth
served at `/api/auth/*`, and renders Rasa Pro as part of this chart instead of
as a subchart. It **requires Studio ≥ 2.0.0**.

**Check your cluster version first.** 3.0.0 raises the chart's floor to
Kubernetes **1.31**, up from the 1.23 that 2.x enforced. On an older cluster `helm upgrade` refuses to run and
nothing below this line applies: upgrade the cluster, or stay on 2.x.

Five things need work **outside** your values file. Everything else is a values
edit or a changed default.

### 1. Delete the old topology — Helm will not

Helm only removes resources it still renders. The `backend`, `web-client` and
standalone `event-ingestion` objects are gone from the chart, so they survive
the upgrade and keep serving traffic from the old image.

```console
kubectl delete deployment,svc,ingress,sa,hpa -l app.kubernetes.io/component=studio-backend -n my-namespace
kubectl delete deployment,svc,ingress,sa -l app.kubernetes.io/component=studio-web-client -n my-namespace
kubectl delete deployment,sa,hpa -l app.kubernetes.io/component=studio-event-ingestion -n my-namespace
```

Also remove old Jobs and ServiceAccounts named `*-database-migration` or
`*-db-migration`.

### 2. Delete the old Rasa Pro Ingress before `helm upgrade`

Applies with Rasa Pro enabled, which is the default. Every Rasa Pro object is
renamed (see [Rasa Pro is part of this chart](#rasa-pro-is-part-of-this-chart)),
so Helm removes the old `rasapro` Deployment, Service and ServiceAccount itself.
The Ingress is the exception that bites: the new `<fullname>-rasa-pro` Ingress
claims the same host and paths while the old one still exists, and the
ingress-nginx admission webhook rejects the upgrade.

```console
kubectl delete ingress rasapro -n my-namespace
helm upgrade my-release oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/studio -n my-namespace
```

The old name is whatever `rasa.fullnameOverride` was set to — `rasapro` by
default. Expect Rasa Pro to be unavailable from the delete until the new pod is
Ready.

### 3. Keycloak is gone — check Better Auth before dropping its database

Authentication is Better Auth on the app at `/api/auth/*`. There is no `/auth`
ingress and no Keycloak Deployment. Helm prunes the Keycloak resources that
belonged to the release; if any survive:

```console
kubectl delete deployment,svc,ingress,sa,networkpolicy -l app.kubernetes.io/component=studio-keycloak -n my-namespace
```

Confirm your users exist in Better Auth **before** dropping the Keycloak
Postgres database, then remove the unused `KEYCLOAK_*` keys from
`studio-secrets`. The values keys `keycloak`, `config.keycloak` and
`config.database.keycloakDatabaseName` are ignored, not rejected — delete them.

### 4. `networkPolicy.denyAll` now needs three more keys

Policies are scoped to the release's own pods instead of every pod in the
namespace, and the DNS policy matches `kubernetes.io/metadata.name` rather than
a `name: kube-system` label that neither EKS nor GKE applies. If you relied on
this chart imposing a namespace-wide default-deny, it no longer does.

With `denyAll` set you must also supply `dnsNamespace`, `egressPorts` and
`allowIngressFrom`, or Studio cannot reach its database and nothing can reach
Studio. `egressPorts` defaults to 443 and 80 only — add your database, Kafka and
object-storage ports. See [Network Policies](README.md#network-policies).

### 5. `rasaPro.persistence.storageClassName` is now required

Only when the Rasa Pro model service is enabled and `rasaPro.persistence.create`
is `true`. A fresh install refuses to render without it:

```
rasaPro.persistence.storageClassName is required when rasaPro.persistence.create is true. ...
```

```yaml
rasaPro:
  persistence:
    create: true
    storageClassName: gp3   # kubectl get storageclass
```

Leaving it unset installed fine and broke on the next deploy. The chart rendered
the key with a null value, and a field the chart renders is a field Helm manages.
At install the `DefaultStorageClass` admission plugin substituted the cluster
default; every later `helm upgrade` reconciled that drift back towards null, and
a PersistentVolumeClaim spec is immutable:

```
spec: Forbidden: spec is immutable after creation
```

On a cluster with no default StorageClass there was nothing to substitute, so the
claim simply stayed `Pending` with nothing explaining why.

**If you already have a claim**, set the value to the class it is bound to — that
single edit also unblocks your upgrades:

```console
$ kubectl get pvc rasa-pro-data-pvc-<namespace> -n <namespace> \
    -o jsonpath='{.spec.storageClassName}'
```

### Renamed and removed keys

Old keys are **ignored, not rejected**, so anything left behind is silently
dropped. The exceptions are `eventIngestion.enabled` and the top-level `rasa` key, which fail the render.

| old | new |
|---|---|
| `backend.*` | `app.*` |
| `webClient.environmentVariables`, `app.webClient.environmentVariables` | `app.webClient.config` |
| `backend.environmentVariables`, `app.environmentVariables` | `app.env` |
| `backend.migration.environmentVariables`, `app.migration.environmentVariables` | `app.migration.env` |
| `eventIngestion.environmentVariables` | `eventIngestion.env` |
| `eventIngestion.enabled` | `eventIngestion.mode` — **rejected at render time** |
| `config.ingressHost` (and the `&dns_hostname` anchor) | `global.ingressHost` |
| `config.ingressClassName` | `global.ingressClassName` |
| `config.ingressAnnotations` | `global.ingressAnnotations` |
| `global.additionalDeploymentLabels` | `global.extraDeploymentLabels` |
| `app.additionalContainers` | `app.extraContainers` |
| `eventIngestion.additionalContainers` | `eventIngestion.extraContainers` |
| `app.ingress.additionalAnnotations` | `app.ingress.extraAnnotations` |
| `rasa.*` | `rasaPro.*` — **rejected at render time**, see [Rasa Pro is part of this chart](#rasa-pro-is-part-of-this-chart) |
| `keycloak`, `config.keycloak`, `config.database.keycloakDatabaseName` | removed |
| `config.database.preferSSL`, `config.database.rejectUnauthorized` | removed. Studio 2 did not read the `DB_SSL` and `DB_REJECT_UNAUTHORIZED` variables that the migration Job got from them. Set `sslmode` in `config.database.queryParams` |

Nulling a top-level block to disable it no longer works: `config`, `app`,
`global`, `networkPolicy` and `eventIngestion` are `required` in
`values.schema.json`, so `networkPolicy: null` is rejected at install time
rather than producing a nil-pointer render error.

### Environment variables are native `EnvVar` lists

`app.env`, `app.migration.env` and `eventIngestion.env` take the Kubernetes
shape — `- name` with `value` or `valueFrom` — replacing the old
`KEY: {value: ...}` / `KEY: {secret: {name, key}}` maps.

```yaml
# Before
backend:
  environmentVariables:
    LOG_LEVEL: {value: "debug"}
    API_KEY: {secret: {name: "studio-secrets", key: "API_KEY"}}

# After
app:
  env:
    - name: LOG_LEVEL
      value: "debug"
    - name: API_KEY
      valueFrom:
        secretKeyRef:
          name: studio-secrets
          key: API_KEY
```

Two behaviour changes come with it. Keys render **verbatim** — there is no
automatic upper-casing. And a user-supplied list **replaces the chart defaults
wholesale**, so copy across any default you still want.

### Web client configuration

`app.webClient.config` is a plain `KEY: "value"` map of browser `window.*`
globals mounted into `config.js`. It is not container environment, and flag
values always render as quoted strings.

```yaml
# Before
webClient:
  environmentVariables:
    FEATURE_FLAG_EXAMPLE: "true"

# After
app:
  webClient:
    config:
      FEATURE_FLAG_EXAMPLE: "true"
```

Studio no longer reads `MS_API_URL` or `COPILOT_API_URL`, in `app.env` or in
`app.webClient.config`. Set `RASA_PRO_URL` in `app.env` instead. See the table
in the next section.

### Rasa Pro runs the combined builder service

`rasaPro.enabled: true` starts `python -m rasa.combined_builder_service`. It serves
`/modelservice` and the builder routes, which Copilot uses, under
`/builderservice`.

> **The builder has no login check yet.** Anyone who can reach the model service
> host can read and change every agent through `/builderservice`, and use the
> model key, until Rasa Pro adds service authentication. Limit who can reach
> the host.

What to check in your values:

| if you set | then |
|---|---|
| `rasaPro.image.tag` | Use a Rasa Pro build that contains `rasa.combined_builder_service`, and the full image, not the lite one. An older image fails at start with `No module named rasa.combined_builder_service`. |
| `rasaPro.ingress.hostName` (every split-host install) | Set the host only. The paths are fixed to `/modelservice` and `/builderservice`. There is no way to add a catch-all `/` path, which is deliberate: the service also serves `/webhooks/...`, `/inspector.io` and `/swagger...` at the root with no login check. |
| `rasaPro.persistence` | Turn it on if you use Copilot. The old subchart default mounted no volume. 3.0.0 mounts an `emptyDir` at `/app/working-data` (cap it with `rasaPro.persistence.emptyDir.sizeLimit`). It survives container restarts but not pod replacement, so the builder's agents and Copilot history are lost on `helm upgrade`. |
| `app.webClient.config.MS_API_URL` or `COPILOT_API_URL` | Remove them. The chart no longer renders them, and Studio no longer reads them. The browser calls Rasa Pro through Studio. |
| `MS_API_URL` or `COPILOT_API_URL` in `app.env` | Replace both with one `RASA_PRO_URL`, the Rasa Pro root URL without a path. Studio no longer reads the old names. |

Expect the pod to need about 2 GB of memory at rest, before any training.

### Ingress host configuration

The `&dns_hostname` YAML anchor and `config.ingressHost` are removed, and a
value left there is silently ignored — move it before upgrading.

- **Single host:** set `global.ingressHost` once. The app ingress, the Rasa Pro
  model-service ingress, and every derived URL (`RASA_MODEL_SERVER_BASE_URL`,
  `WEB_CLIENT_URL`, `CORS_ORIGINS`) follow it.
- **Split host:** leave `global.ingressHost` **unset** and set
  `app.ingress.hostName` and `rasaPro.ingress.hostName`.

The two are mutually exclusive by design: `global.ingressHost` overrides the
per-component hosts whenever it is set.

Class and annotations moved to `global` so one value covers both the app and the
Rasa Pro ingress; the old `config.*` keys only reached the app, and operators
had to set the same values twice.

> **Precedence flipped.** `global.ingressClassName` and
> `global.ingressAnnotations` are now a *baseline*: a per-ingress
> `className` or `extraAnnotations` entry **wins** on a key conflict, where
> `config.ingressAnnotations` previously won. This is the same rule
> the Rasa Pro ingress follows. If you relied on the global value overriding a per-ingress one,
> that annotation now resolves the other way.

### Changed defaults and behaviour

| change | what to do |
|---|---|
| Event ingestion topology is explicit | Pick one `eventIngestion.mode`: `disabled` (default, no consumer; Mantle agents send events over HTTP), `colocated` (consumers on the app pod), or `separate` (a sibling `{release}-app-ingestion` Deployment). A Kafka install must set `colocated` or `separate`, or Studio stops reading the topic without any error. In `separate` the app pod gets `ENABLE_EVENT_INGESTION=false` and no `KAFKA_*` variables at all, so the two can never double-consume. |
| `rasaPro.env` appends, and cannot re-declare the credentials | The old `rasa.overrideEnv` replaced the chart's list wholesale. `rasaPro.env` is appended after `RASA_LICENSE` and `OPENAI_API_KEY`, which the chart sets from `rasaPro.license` and `rasaPro.openaiApiKey`. Declaring either name in `rasaPro.env` fails the render, naming the variable. `STUDIO_EVENTS_CLIENT_SECRET` fails the same way: set it with `app.previewEventsSecret`. |
| `studio-secrets` needs two new keys | Add `STUDIO_ENCRYPTION_KEY` (32 random bytes, base64url, no padding) and `STUDIO_EVENTS_CLIENT_SECRET` (`rsc_` plus random characters) before the upgrade, or the app and Rasa Pro pods do not start. The README, "Create the `studio-secrets` Secret", has the commands. Never change `STUDIO_ENCRYPTION_KEY` after the first start. To read them from another Secret, set `app.encryptionKey` and `app.previewEventsSecret`. Remove any `app.env` entry for either name: the render fails when `app.env` declares one. |
| Studio no longer reads `KAFKA_CUSTOM_SSL` | Remove it from `eventIngestion.env`. A file in `KAFKA_CA_FILE`, `KAFKA_CERT_FILE` or `KAFKA_KEY_FILE` turns TLS on by itself, and the connection then uses the files. Without certificate files, set `KAFKA_ENABLE_SSL` to `"true"`. |
| `config.database.host` must be a real host | There is no default. The schema rejects an unset or empty value at install time with `at '/config/database': missing property 'host'`. |
| The Studio app needs a host | Set `global.ingressHost` or `app.ingress.hostName`, also when `app.ingress.enabled` is false. Better Auth, the Rasa Pro token issuer and the browser URLs are built from it, so the render fails without one. Before, the chart rendered `http://` and relative browser URLs. |
| `config.connectionType` defaults to `https` | Every browser-facing URL the chart derives (`WEB_CLIENT_URL`, `BETTER_AUTH_BASE_URL`, `window.API_ENDPOINT`, `RASA_MODEL_SERVER_BASE_URL`, `CORS_ORIGINS`, `STUDIO_TOKEN_ISSUER`) is now `https://`. That is right when TLS ends at the ingress or a load balancer. Without any TLS in front of Studio (kind, local, internal plain HTTP), set `config.connectionType: http`, or login fails. In-cluster calls stay `http://`. |
| `Chart.yaml` declares `appVersion`, which drives the image tag | `tag` is empty by default and follows `appVersion`, so **a chart upgrade moves the image**. Set an exact tag to pin. |
| Restricted Pod Security Standard by default | `seccompProfile: RuntimeDefault` is on for the app and ingestion containers, so existing installs inherit it. The chart installs into a namespace labelled `pod-security.kubernetes.io/enforce=restricted` unmodified. |
| `automountServiceAccountToken: false` on all four pod specs | App, migration Job, separate ingestion and the test hook lose the API token. No Studio component calls the Kubernetes API; set `app.automountServiceAccountToken: true` (or the `app.migration.*` / `eventIngestion.*` equivalent) for a sidecar that does. |
| The migration Job is bounded | `app.migration.backoffLimit` and `app.migration.activeDeadlineSeconds` cap it. A failed Job persists for debugging and is deleted before the next attempt by `hook-delete-policy: before-hook-creation,hook-succeeded`. |

### Rasa Pro is part of this chart

Rasa Pro is no longer a subchart. The `rasa` OCI dependency is gone, so there is
nothing to fetch with `helm dependency`, and the chart renders Rasa Pro from the
top-level `rasaPro` key. A leftover `rasa:` block in your values **fails the
render** with a pointer to this section, instead of being silently ignored.

Keys are listed as set under `rasa:` in your Studio values. The subchart used
`extra*` names (`additional*` in 2.x); both spellings are covered.

| Old | New |
|---|---|
| `rasa.enabled` | `rasaPro.enabled` |
| `rasa.replicaCount` | `rasaPro.replicaCount` (only `0` or `1` is accepted) |
| `rasa.image.{repository,tag,pullPolicy}` | `rasaPro.image.{repository,tag,pullPolicy}` |
| `rasa.imagePullSecrets` / `imagePullSecrets` | inherited from the top-level `imagePullSecrets`, which Rasa Pro now uses too. `rasaPro.imagePullSecrets` is not a key and the schema rejects it |
| `rasa.overrideEnv` license / OpenAI entries | `rasaPro.license` / `rasaPro.openaiApiKey` |
| other `rasa.overrideEnv` entries | `rasaPro.env` |
| `rasa.extraEnv` (2.x: `additionalEnv`) | `rasaPro.env` |
| `rasa.envFrom` | `rasaPro.envFrom`. The `shared-environment` ConfigMap is gone: `RASA_MODEL_SERVER_BASE_URL`, `CORS_ORIGINS` and `STUDIO_AUTH_URL` are set in the container `env`. To override one, set it in `rasaPro.env`; an `envFrom` source cannot override it. |
| `rasa.initContainers` | `rasaPro.initContainers` |
| `rasa.extraContainers` (2.x: `additionalContainers`) | `rasaPro.extraContainers` |
| `rasa.extraVolumes` / `extraVolumeMounts` (2.x: `volumes` / `volumeMounts`) | `rasaPro.extraVolumes` / `rasaPro.extraVolumeMounts` |
| `rasa.podSecurityContext` | `rasaPro.podSecurityContext` (unchanged) |
| `rasa.containerSecurityContext` | `rasaPro.securityContext` (renamed; same fields, `enabled` gates it) |
| `rasa.automountServiceAccountToken` | `rasaPro.automountServiceAccountToken` |
| `rasa.livenessProbe` / `readinessProbe` | `rasaPro.livenessProbe` / `readinessProbe` (same shape) |
| — (new in 3.0.0) | `rasaPro.startupProbe`, on by default: `/modelservice/health`, 10s × 30 (up to 5 min to boot) |
| `rasa.terminationGracePeriodSeconds` | `rasaPro.terminationGracePeriodSeconds` |
| `rasa.podAnnotations` | `rasaPro.podAnnotations` |
| `rasa.nodeSelector` / `tolerations` / `affinity` | `rasaPro.nodeSelector` / `tolerations` / `affinity`. New: when empty, Rasa Pro now inherits `config.nodeSelector` / `tolerations` / `affinity`, which the old subchart ignored. Set the `rasaPro` key to keep Rasa Pro off a node pool you pinned Studio to. |
| `rasa.service.port` / `annotations` | `rasaPro.service.port` / `annotations` |
| `rasa.service.{type,targetPort,nodePort,loadBalancerIP,externalTrafficPolicy}` | removed. The Service is always `ClusterIP` and targets container port 8000 |
| `rasa.ingress.enabled` / `labels` / `tls` | `rasaPro.ingress.enabled` / `labels` / `tls` |
| `rasa.ingress.hosts[0].host` | `rasaPro.ingress.hostName` (paths are now fixed). Required while the ingress is enabled |
| `rasa.ingress.hosts[1..]` and per-host `paths` | removed. One host, two fixed paths |
| `rasa.ingress.className` | `rasaPro.ingress.className` |
| `rasa.ingress.annotations` | `rasaPro.ingress.extraAnnotations` |
| `rasa.persistence.{create,storageRequests,storageClassName}` | same names under `rasaPro.persistence` |
| `rasa.serviceAccount.*` | `rasaPro.serviceAccount.*` (the default name changed, see Object names) |
| `rasa.resources` | `rasaPro.resources` |
| `rasa.command` / `args` / `extraArgs` | removed. The command is fixed to `python -m rasa.combined_builder_service` |
| `rasa.strategy` | removed. Always `Recreate` |
| `rasa.lifecycle` | removed |
| `rasa.rasa.*` (license, authToken, jwtSecret, cors, telemetry, logging, integrations, ...) and `rasa.mountModelsVolume` | removed. The combined builder service does not read them. Pass settings as `rasaPro.env` |
| `rasa.fullnameOverride` / `nameOverride` | removed |
| `rasa.persistence.storageCapacity` / `hostPath` | removed |
| `rasa.autoscaling` / `podDisruptionBudget` / `topologySpreadConstraints` | removed |
| `rasa.hostNetwork` / `dnsPolicy` / `dnsConfig` / `podLabels` / `deploymentLabels` / `deploymentAnnotations` | inherited from the same top-level keys. `rasa.hostAliases` is removed |
| `rasa.global.*` | the top-level `global.*` |
| `rasa.networkPolicy` | top-level `networkPolicy` |

**Licence key.** The old `rasa.overrideEnv` entry for `RASA_PRO_LICENSE` or
`RASA_LICENSE` becomes a secret reference, which the chart exposes as
`RASA_LICENSE`:

```yaml
rasaPro:
  license:
    secretName: studio-secrets
    secretKey: RASA_PRO_LICENSE_SECRET_KEY
```

The same shape applies to `rasaPro.openaiApiKey`. The defaults match the
`studio-secrets` keys 2.x used, so an unchanged Secret needs no edit.

**Object names.** Every Rasa Pro object is renamed from `rasapro` to
`<release>-studio-rasa-pro` (`<release>-rasa-pro` when the release name already
contains `studio`), so Helm removes the old ones itself.

> **ServiceAccount and Service names change.** The ServiceAccount is now
> `<fullname>-rasa-pro` instead of `rasapro`, and so is the in-cluster Service.
> Two things break silently:
>
> - **IRSA and GKE Workload Identity.** IAM role trust policies pin
>   `system:serviceaccount:<namespace>:rasapro` and GKE bindings pin
>   `<namespace>/rasapro`. After the upgrade the role annotation is still
>   injected but the token exchange is denied. Either update the trust policy or
>   binding to the new name, or keep the old one with
>   `rasaPro.serviceAccount.name: rasapro`.
> - **Anything addressing the old Service.** A hardcoded `http://rasapro` (an
>   `app.env` `RASA_PRO_URL`, another workload) no longer resolves. Point it at
>   `<fullname>-rasa-pro`, or use the public ingress host.
>
> `<fullname>` is `<release>-studio`, or just `<release>` when the release name
> already contains `studio`.

The PersistentVolumeClaim keeps its name, `rasa-pro-data-pvc-<namespace>`, so
stored models, agents and Copilot history survive. Delete the old Ingress first,
see step 2.

**Single replica, no autoscaling.** `rasaPro.replicaCount` must be `0` or `1`
(any other value fails the render), and there is no HPA, PodDisruptionBudget or
`topologySpreadConstraints`.

**Network policies cover Rasa Pro.** The Studio policies now select the Rasa Pro
pods too, replacing `rasa.networkPolicy`. With `networkPolicy.enabled`, Rasa Pro
egress is limited to `networkPolicy.egressPorts`, and Rasa Pro needs **443** for
LLM providers and licence checks. The chart adds
`<fullname>-rasa-pro-kubelet-access` and `<fullname>-rasa-pro-allow-ingress`
policies for probes and ingress on port 8000.

**The app and Rasa Pro reach each other.** The app forwards browser calls to
Rasa Pro on port 8000, and Rasa Pro calls the app back on `STUDIO_AUTH_URL`
(`app.service.targetPort`, 4000 by default). With `networkPolicy.enabled`, the
`<fullname>-app-allow-rasa-pro` and `<fullname>-rasa-pro-allow-app` policies
allow both directions. If you added port 4000 to `networkPolicy.egressPorts` or
a Rasa Pro peer to `networkPolicy.allowIngressFrom` for this, you can remove them.

> **You are not affected by the Rasa Pro licence Secret rename.** The standalone
> chart renamed `rasaProLicense` to `rasa.license` with upper-snake-case Secret
> keys. Studio does not use that wiring: `rasaPro.license` reads the same
> `studio-secrets` key as before, so your existing Secret keys are untouched.
