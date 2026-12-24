# Upgrading the Rasa Studio chart to 3.0.0

Chart 3.0.0 replaces the `backend`, `web-client` and `event-ingestion`
Deployments with one `app` Deployment on the unified `studio` image, replaces
Keycloak with Better Auth at `/api/auth/*`, and renders Rasa Pro itself under the
`rasaPro` key instead of as a subchart. Read this page before you run
`helm upgrade` on a 2.x release. For everything else, see [README.md](README.md).

## Before you start

- **Kubernetes 1.31 or later.** On an older cluster `helm upgrade` refuses to
  run. Upgrade the cluster first, or stay on chart 2.x. The supported Helm
  versions are listed under [Prerequisites](README.md#prerequisites).
- **Studio 2.0.0 or later.** The chart runs the unified `studio` image, and its
  tag is `<appVersion>-latest` unless you set `tag`.
- **Back up the Studio database.** The upgrade runs schema migrations, and
  `helm rollback` does not undo them.
- **Plan a short downtime.** Step 6 deletes the old Ingresses. Studio is
  unreachable until the new `app` pod is Ready.

## Steps

Do steps 1 to 5 in your values file and Secrets first. Step 6 is the upgrade
itself, and step 7 is cleanup afterwards.

In the commands below, `<fullname>` is `<release>-studio`, or just `<release>`
when the release name already contains `studio`.

### 1. Add three keys to `studio-secrets`

The app and Rasa Pro pods do not start without them:

```console
kubectl create secret generic studio-secrets --dry-run=client -o yaml \
    --from-literal=AUTH_SECRET="$(openssl rand -base64 48)" \
    --from-literal=STUDIO_ENCRYPTION_KEY="$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=')" \
    --from-literal=STUDIO_EVENTS_CLIENT_SECRET="rsc_$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=')" \
  | kubectl patch secret studio-secrets -n my-namespace --type merge --patch-file /dev/stdin
```

- **`AUTH_SECRET`** signs sessions and tokens. At least 32 characters.
- **`STUDIO_ENCRYPTION_KEY`** encrypts the secrets Studio stores. **Never change
  it** after the first start: Studio cannot read what it stored with the old key.
- **`STUDIO_EVENTS_CLIENT_SECRET`** lets preview bots in Rasa Pro send events to
  Studio.

To read them from another Secret, set `app.authSecret`, `app.encryptionKey` and
`app.previewEventsSecret`. Remove any `app.env` entry with one of these names:
the render fails when `app.env` declares one.

### 2. Keep the Rasa Pro volume

Chart 2.x created the claim `rasa-pro-data-pvc-<namespace>` by default. 3.0.0
does not, so with default values `helm upgrade` **deletes the claim**, and with a
`Delete` reclaim policy its volume and the trained models, agents and Copilot
history on it.

If the claim exists, keep it by adding this to your values file, with the
class the claim is bound to:

```console
kubectl get pvc rasa-pro-data-pvc-my-namespace -n my-namespace -o jsonpath='{.spec.storageClassName}'
```

```yaml
rasaPro:
  persistence:
    create: true
    storageClassName: gp3   # the class printed above
```

The claim keeps its name, so the new Rasa Pro pod mounts the same volume.
Without persistence, Rasa Pro uses an `emptyDir` that is lost whenever the pod
is replaced.

### 3. Set the host and the URL scheme

- Set `global.ingressHost` (one host for everything) or `app.ingress.hostName`.
  It is required even with `app.ingress.enabled: false`: Better Auth and the
  browser URLs are built from it, and the render fails without one.
- `config.connectionType` now defaults to `https`. Set it to `http` if no TLS
  sits in front of Studio (for example kind or plain HTTP inside a network), or
  login fails.

See [Ingress hosts](#ingress-hosts) for the split-host setup.

### 4. Add the network policy keys

Only if you set `networkPolicy.denyAll`. Policies now cover only this release's
pods, not the whole namespace. Also set `dnsNamespace`, `egressPorts` and
`allowIngressFrom`, or Studio cannot reach its database and nothing can reach
Studio. `egressPorts` defaults to 443 and 80: add your database, Kafka and
object-storage ports. See [Network Policies](README.md#network-policies).

### 5. Check what points at the old Rasa Pro names

Every Rasa Pro object is renamed from `rasapro` to `<fullname>-rasa-pro`.

- **IRSA or GKE Workload Identity:** trust policies and bindings that name the
  `rasapro` ServiceAccount stop working. Update them to `<fullname>-rasa-pro`,
  or keep the old name with `rasaPro.serviceAccount.name: rasapro`.
- **Anything that calls `http://rasapro`** (an `app.env` `RASA_PRO_URL`, another
  workload): point it at `http://<fullname>-rasa-pro`.

### 6. Delete the old Ingresses, then upgrade

Move your values to the new keys first ([Update your values](#update-your-values)).
Then render the release with your updated values file and check the output:

```console
helm template my-release oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/studio \
  --version 3.0.0 -f values.yaml -n my-namespace > rendered.yaml
grep -n 'rasa-pro-data-pvc' rendered.yaml
```

If you have the claim from step 2, the `grep` must find it. If it doesn't, stop
and fix `rasaPro.persistence`.

With the claim kept, stop the 2.x Rasa Pro pod before the upgrade. Helm removes
the old `rasapro` Deployment and creates the new one in the same step, so the
old pod can still be writing when the new one mounts the claim, and
`ReadWriteOnce` allows that on one node:

```console
kubectl scale deployment rasapro --replicas=0 -n my-namespace
kubectl get pods -n my-namespace | grep rasapro   # repeat until it prints nothing
```

The old `backend` and `web-client` Ingresses route `/api` and `/` on the same
host as the new `app` Ingress, and the ingress-nginx admission webhook rejects
the upgrade while they exist. They have no component label, so delete them by
name:

```console
kubectl delete ingress <fullname>-backend <fullname>-web-client -n my-namespace
helm upgrade my-release oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/studio \
  --version 3.0.0 -f values.yaml -n my-namespace
```

Helm removes every other 2.x object itself: the old Deployments, Services,
Ingresses, ServiceAccounts and the `shared-environment` ConfigMap, including
Keycloak and the old `rasapro` objects.

If the upgrade fails with `host "…" and path "…" is already defined in ingress
…`, delete the Ingress the message names and run the same `helm upgrade` again.
If you set `rasaPro.ingress.enabled: true` and your 2.x `rasapro` Ingress routed
`/modelservice` or `/builderservice` on the same host, that includes `rasapro`.

The migration Job runs before Helm changes anything. If `helm upgrade` seems to
hang, check the `<fullname>-app-migration` pod: an image that cannot be pulled
shows only as `Pulling`.

### 7. After the upgrade

- **Keycloak:** confirm your users exist in Better Auth **before** you drop the
  Keycloak database. Then remove the `KEYCLOAK_*` keys from `studio-secrets`.
- **Old migration objects:** delete a `<fullname>-database-migration` Job if
  the last 2.x migration failed, and a `<fullname>-db-migration` ServiceAccount
  if you set `backend.migration.serviceAccount.create`. Helm does not track
  hook objects, so it never removes them.

## Update your values

Old keys are **ignored, not rejected**, so anything left under them is silently
dropped. The exceptions are `eventIngestion.enabled`,
`config.database.backendDatabaseName` and the top-level `rasa` key, which fail
the render.

### Renamed and removed keys

| Old | New |
|---|---|
| `backend.*` | `app.*` |
| `webClient.environmentVariables`, `app.webClient.environmentVariables` | `app.webClient.config` |
| `VOICE_INSPECTOR_ENABLED`, `SILENCE_TIMEOUT_ENABLED`, `EDIT_SYSTEM_RESPONSES_ENABLED` (web client flags) | removed. Studio 2 does not read them; under `app.webClient.config` they are ignored |
| `backend.environmentVariables`, `app.environmentVariables` | `app.env` |
| `backend.migration.environmentVariables`, `app.migration.environmentVariables` | `app.migration.env` |
| `eventIngestion.environmentVariables` | `eventIngestion.env` |
| `eventIngestion.enabled` | `eventIngestion.mode`. **Fails the render** |
| `config.ingressHost` (and the `&dns_hostname` anchor) | `global.ingressHost` |
| `config.ingressClassName` | `global.ingressClassName` |
| `config.ingressAnnotations` | `global.ingressAnnotations` |
| `global.additionalDeploymentLabels` | `global.extraDeploymentLabels` |
| `app.additionalContainers` | `app.extraContainers` |
| `eventIngestion.additionalContainers` | `eventIngestion.extraContainers` |
| `eventIngestion.kafkaClientId` | removed. Set `KAFKA_CLIENT_ID` in `eventIngestion.env` (app default `kafka-python-rasa`, same as the old chart default) |
| `app.ingress.additionalAnnotations` | `app.ingress.extraAnnotations` |
| `rasa.*` | `rasaPro.*`. **Fails the render**. See [Rasa Pro keys](#rasa-pro-keys) |
| `config.database.backendDatabaseName` | `config.database.databaseName`. **Fails the render**. Move the value unchanged, string or Secret reference: the new default `studio` would otherwise point the migration Job and the app at a different database |
| `keycloak`, `config.keycloak`, `config.database.keycloakDatabaseName` | removed |
| `config.database.preferSSL`, `config.database.rejectUnauthorized` | removed. Studio 2 did not read the `DB_SSL` and `DB_REJECT_UNAUTHORIZED` variables they set. Set `sslmode` in `config.database.queryParams` |

### Environment variables are `EnvVar` lists

`app.env`, `app.migration.env` and `eventIngestion.env` take the Kubernetes
shape, `- name` with `value` or `valueFrom`:

```yaml
# 2.x
backend:
  environmentVariables:
    LOG_LEVEL: {value: "debug"}
    API_KEY: {secret: {name: "studio-secrets", key: "API_KEY"}}

# 3.0.0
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

Names render exactly as written, with no upper-casing. A list you set
**replaces the chart's defaults**, so copy across any default you still want.

### Web client configuration

`app.webClient.config` is a plain `KEY: "value"` map of browser `window.*`
globals in `config.js`, not container environment. Values always render as
quoted strings.

```yaml
# 2.x
webClient:
  environmentVariables:
    FEATURE_FLAG_EXAMPLE: "true"

# 3.0.0
app:
  webClient:
    config:
      FEATURE_FLAG_EXAMPLE: "true"
```

Studio no longer reads `MS_API_URL` or `COPILOT_API_URL`, in either place.
Remove them. For an external Rasa Pro, set its root URL, without a path, as
`RASA_PRO_URL` in `app.env`.

### Ingress hosts

- **One host:** set `global.ingressHost`. The app Ingress, the Rasa Pro Ingress
  (when enabled) and every derived URL use it.
- **Separate hosts:** leave `global.ingressHost` unset and set
  `app.ingress.hostName`, plus `rasaPro.ingress.hostName` if you enable the Rasa
  Pro Ingress. `global.ingressHost` overrides both whenever it is set.

`global.ingressClassName` and `global.ingressAnnotations` apply to both
Ingresses. **On a conflict the per-Ingress value now wins**
(`className`, `extraAnnotations`). In 2.x, `config.ingressAnnotations` won.

### Rasa Pro keys

Paths are as they appear in 2.x Studio values. The Rasa Pro server settings sit
under `rasa.rasa`; the rest under `rasa`. If you tried an early 3.0.0 release
candidate, the server settings sat one level up, under `rasa`.

| 2.x | 3.0.0 |
|---|---|
| `rasa.enabled` | `rasaPro.enabled` |
| `rasa.rasa.replicaCount` | `rasaPro.replicaCount`. Only `0` or `1` |
| `rasa.rasa.image.{repository,tag,pullPolicy}` | `rasaPro.image.{repository,tag,pullPolicy}` |
| `rasa.imagePullSecrets` | the top-level `imagePullSecrets`, which Rasa Pro now uses too |
| `rasa.rasa.overrideEnv`: the licence and OpenAI entries | `rasaPro.license`, `rasaPro.openaiApiKey` (see below) |
| `rasa.rasa.overrideEnv`: other entries, `rasa.rasa.additionalEnv` | `rasaPro.env`, appended after the chart's entries |
| `rasa.rasa.envFrom` | `rasaPro.envFrom`. The `shared-environment` ConfigMap is gone; to change `RASA_MODEL_SERVER_BASE_URL`, `CORS_ORIGINS` or `STUDIO_AUTH_URL`, set it in `rasaPro.env` |
| `rasa.rasa.initContainers` | `rasaPro.initContainers` |
| `rasa.rasa.additionalContainers` | `rasaPro.extraContainers` |
| `rasa.rasa.volumes`, `rasa.rasa.volumeMounts` | `rasaPro.extraVolumes`, `rasaPro.extraVolumeMounts` |
| `rasa.rasa.podSecurityContext` | `rasaPro.podSecurityContext` |
| `rasa.rasa.containerSecurityContext` | `rasaPro.securityContext` |
| `rasa.rasa.livenessProbe`, `readinessProbe` | `rasaPro.livenessProbe`, `readinessProbe` |
| `rasa.rasa.terminationGracePeriodSeconds`, `podAnnotations`, `resources` | same names under `rasaPro` |
| `rasa.rasa.nodeSelector`, `tolerations`, `affinity` | same names under `rasaPro`. When empty, Rasa Pro now inherits `config.nodeSelector`, `tolerations` and `affinity` |
| `rasa.rasa.service.port`, `annotations` | `rasaPro.service.port`, `annotations`. Other service fields are removed: always `ClusterIP` on port 8000 |
| `rasa.rasa.ingress.enabled`, `labels`, `tls` | `rasaPro.ingress.enabled` (now `false` by default), `labels`, `tls` |
| `rasa.rasa.ingress.hosts[0].host` | `rasaPro.ingress.hostName`. Paths are fixed to `/modelservice` and `/builderservice` |
| `rasa.rasa.ingress.className`, `annotations` | `rasaPro.ingress.className`, `extraAnnotations` |
| `rasa.rasa.persistence.{create,storageRequests,storageClassName}` | same names under `rasaPro.persistence`. `create` now defaults to `false` (see [step 2](#2-keep-the-rasa-pro-volume)) |
| `rasa.rasa.serviceAccount.*` | `rasaPro.serviceAccount.*`. The default name changes (see [step 5](#5-check-what-points-at-the-old-rasa-pro-names)) |
| `rasa.global.*`, `rasa.networkPolicy`, `rasa.hostNetwork`, `rasa.dnsPolicy`, `rasa.dnsConfig`, `rasa.podLabels`, `rasa.deploymentLabels`, `rasa.deploymentAnnotations` | the same top-level keys |
| `rasa.rasa.command`, `args`, `additionalArgs`, `strategy`, `lifecycle`, `settings`, `autoscaling`, `topologySpreadConstraints`; `rasa.rasa.persistence.storageCapacity`, `hostPath`; `rasa.fullnameOverride`, `nameOverride`, `hostAliases`, `rasaProLicense`, `rasaProServices`, `actionServer`, `duckling` | removed. The command is fixed to `python -m rasa.combined_builder_service`, with a `Recreate` strategy. Pass other settings as `rasaPro.env` |

**Licence key.** The `RASA_PRO_LICENSE` entry in `rasa.rasa.overrideEnv` becomes
a secret reference, exposed as `RASA_LICENSE`. The defaults read the same
`studio-secrets` keys as 2.x, so an unchanged Secret needs no edit:

```yaml
rasaPro:
  license:
    secretName: studio-secrets
    secretKey: RASA_PRO_LICENSE_SECRET_KEY
  openaiApiKey:
    secretName: studio-secrets
    secretKey: OPENAI_API_KEY_SECRET_KEY
```

Declaring `RASA_LICENSE`, `OPENAI_API_KEY` or `STUDIO_EVENTS_CLIENT_SECRET` in
`rasaPro.env` fails the render.

### Don't set a block to `null`

`config`, `app`, `global`, `networkPolicy` and `eventIngestion` are required by
the schema, so `networkPolicy: null` is rejected at install time.

## What behaves differently

| Change | What to do |
|---|---|
| Event ingestion is off by default | Pick one `eventIngestion.mode`: `disabled` (default; Mantle agents send events over HTTP), `colocated` (consumers in the app pod) or `separate` (a `<fullname>-app-ingestion` Deployment). **With Kafka, set `colocated` or `separate`**, or Studio stops reading the topic without any error. |
| `eventIngestion.env` has no default entries | The 3.0 release candidates defaulted `KAFKA_TOPIC`, `KAFKA_DLQ_TOPIC` and `KAFKA_GROUP_ID` to the app's own defaults (`rasa-events`, `rasa-events-dlq`, `studio`), so removing them changes nothing. If you use SASL, set `KAFKA_SASL_PASSWORD` yourself (a `secretKeyRef` or `envFrom`): the chart no longer injects it from `studio-secrets`. See [Event Ingestion and Kafka](README.md#event-ingestion-and-kafka). |
| Studio no longer reads `KAFKA_CUSTOM_SSL` | Remove it from `eventIngestion.env`. A file in `KAFKA_CA_FILE`, `KAFKA_CERT_FILE` or `KAFKA_KEY_FILE` turns TLS on. Without certificate files, set `KAFKA_ENABLE_SSL` to `"true"`. |
| `config.database.host` has no default | Set it. An empty value is rejected at install time. |
| Browser URLs use `https://` by default | See [step 3](#3-set-the-host-and-the-url-scheme). In-cluster calls stay `http://`. |
| The image tag follows the chart | `tag` is empty and uses `<appVersion>-latest`, so a chart upgrade also upgrades Studio. Rasa rebuilds this tag each day with base image patches. Set `tag` to an exact version, such as `2.0.0`, to pin. |
| The Rasa Pro Ingress is off by default | The browser reaches Rasa Pro through the app's `/api/rasa` proxy. Turn `rasaPro.ingress.enabled` on only for direct access from outside the cluster. |
| Rasa Pro runs the combined builder service | Rasa Pro `3.23.0rc1` or later (default: `3.23.0-mantle-lite`). From `3.23.0rc1` the builder routes need a Studio-issued token; older images have no login check on them. Expect about 2 GB of memory at rest. |
| Rasa Pro has a startup probe | `/modelservice/health`, every 10 s, up to 30 failures (5 minutes to start). |
| One Rasa Pro replica | No HPA, PodDisruptionBudget or topology spread. |
| Network policies cover Rasa Pro | With `networkPolicy.enabled`, Rasa Pro egress is limited to `egressPorts`, and it needs 443 for LLM providers and licence checks. The chart allows app ↔ Rasa Pro traffic itself; remove any port 4000 or Rasa Pro entries you added for that. |
| Product telemetry settings | `app.telemetry.enabled` (default `true`) sends Segment events. Set `app.telemetry.userIdEnabled: false` to keep the events without real user ids, or turn telemetry off. |
| Restricted Pod Security Standard by default | `seccompProfile: RuntimeDefault` on the app and ingestion containers. The chart installs into a `pod-security.kubernetes.io/enforce=restricted` namespace unchanged. |
| No Kubernetes API token in the pods | `automountServiceAccountToken: false`. Set it to `true` for the app, migration or ingestion only for a sidecar that calls the Kubernetes API. |
| The migration Job is bounded | `app.migration.backoffLimit` (3) and `app.migration.activeDeadlineSeconds` (900). A failed Job stays for debugging and is replaced on the next attempt. |
| Rasa Pro licence Secret keys are unchanged | The standalone Rasa Pro chart renamed its licence settings. Studio's `rasaPro.license` reads the same `studio-secrets` key as before. |
