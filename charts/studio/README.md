# studio

A Rasa Studio Helm chart for Kubernetes

![Version: 3.0.2](https://img.shields.io/badge/Version-3.0.2-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 2.0.0](https://img.shields.io/badge/AppVersion-2.0.0-informational?style=flat-square)

## Architecture

The Studio chart deploys a unified Studio image. The app serves both the API and the web client; all components share a single host set via `global.ingressHost` and the `studio-secrets` Kubernetes Secret.

| Component | Description | Ingress path | Toggle |
|-----------|-------------|--------------|--------|
| **app** | Studio API server and web client — handles business logic and data persistence with Better Auth | `/api` and `/` | always on |
| **event-ingestion** | Kafka consumer that writes conversation events to the database | internal | `eventIngestion.mode` (`colocated`, `separate`, or `disabled`) |
| **rasa-pro** | Rasa Pro combined service: the model service and the builder that powers Copilot, in one pod (rendered by this chart) | `/modelservice` and `/builderservice` | `rasaPro.enabled` (default: `true`) |

## Prerequisites

- Kubernetes 1.31 or later. The chart refuses to install on older clusters
- Helm 3.10 or later, or Helm 4. CI tests every change with Helm 3.22.0 and 4.3.0
- A PostgreSQL instance (version 14+ recommended) accessible from the cluster
- A Kafka broker accessible from the cluster, only when `eventIngestion.mode` is `colocated` or `separate`
- A Rasa Pro license key

## Before You Install

### 1. Create the `studio-secrets` Secret

All components read credentials from a single Kubernetes Secret named `studio-secrets` by default.
A ready-made template is included at the chart root of the source checkout. It is
not part of the packaged (OCI) chart, so clone the repository to use it, or create
the Secret with `kubectl create secret` instead:

```console
$ cp charts/studio/secrets.yaml my-studio-secrets.yaml
# Edit my-studio-secrets.yaml — base64-encode each value
$ kubectl apply -f my-studio-secrets.yaml
```

Or create it imperatively:

```console
$ kubectl create secret generic studio-secrets \
    --from-literal=AUTH_SECRET="$(openssl rand -base64 48)" \
    --from-literal=STUDIO_ENCRYPTION_KEY="$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=')" \
    --from-literal=STUDIO_EVENTS_CLIENT_SECRET="rsc_$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=')" \
    --from-literal=INITIAL_ADMIN_PASSWORD="$(openssl rand -base64 18)" \
    --from-literal=DATABASE_PASSWORD="<db-password>" \
    --from-literal=RASA_PRO_LICENSE_SECRET_KEY="<rasa-pro-license>" \
    --from-literal=OPENAI_API_KEY_SECRET_KEY="<openai-api-key>" \
    --from-literal=KAFKA_SASL_PASSWORD="<kafka-sasl-password>"
```

The first four values are random, and the command generates them. Create the Secret once and keep it:

- **`AUTH_SECRET`** signs sessions and tokens. At least 32 characters.
- **`STUDIO_ENCRYPTION_KEY`** encrypts the secrets that Studio stores. 32 bytes, base64url, no padding. **Never change it**: with a new key, Studio cannot read the secrets that it stored.
- **`STUDIO_EVENTS_CLIENT_SECRET`** lets preview bots in Rasa Pro send events to Studio. `rsc_` plus random characters. The app and Rasa Pro read the same key. After you change it, restart both Deployments.

> **Warning:** If a key is missing, the pod that reads it does not start (`CreateContainerConfigError`).

> **Note:** `INITIAL_ADMIN_PASSWORD` is only needed on a fresh install — see ["Initial Admin User"](#initial-admin-user).

> **Note:** The secret name `studio-secrets` is the default referenced throughout `values.yaml`. If you use a different name, override every `secretName` field accordingly.

## Installing the Chart

You can install the chart from either the OCI registry or the GitHub Helm repository.

### Option 1: Install from OCI Registry

To install the chart with the release name `my-release`:

```console
$ helm install my-release oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/studio --version 3.0.2
```

### Option 2: Install from GitHub Helm Repository

First, add the Rasa Helm repository:

```console
$ helm repo add rasa https://helm.rasa.com/charts
$ helm repo update
```

Then install the chart:

```console
$ helm install my-release rasa/studio --version 3.0.2
```

## Quick Start

Minimum `values.yaml` to get Studio running (assumes `studio-secrets` already created):

```yaml
global:
  ingressHost: studio.example.com
  ingressClassName: nginx

config:
  database:
    host: "postgres.example.com"
    username: "studio"
    databaseName: "studio"

# First account on a fresh install — without it nobody can log in.
app:
  initialAdmin:
    email: "admin@example.com"
```

```console
$ helm install my-release rasa/studio -f values.yaml
```

After install, the app migration Job runs automatically as a pre-install hook. Monitor progress with:

```console
$ kubectl get jobs
$ kubectl logs job/my-release-studio-app-migration
```

## Uninstalling the Chart

To uninstall/delete the `my-release` deployment:

```console
$ helm delete my-release
```

The command removes all the Kubernetes components associated with the chart and deletes the release.

## Pull the Chart

You can pull the chart from either source:

### From OCI Registry:

```console
$ helm pull oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/studio --version 3.0.2
```

### From GitHub Helm Repository:

```console
$ helm pull rasa/studio --version 3.0.2
```

## General Configuration

- **imagePullSecrets**: If you're using a private Docker registry, provide the necessary credentials in this section.

> **Note:** For application specific settings, please refer to our [documentation](https://rasa.com/docs/) and bellow you can find the full list of values.

## Initial Admin User

A fresh install has no users, and every later account is invited by an admin — so
the first admin comes from the chart:

```yaml
app:
  initialAdmin:
    email: "admin@example.com"
```

That is the only value needed. The password comes from the `INITIAL_ADMIN_PASSWORD`
key of `studio-secrets`; add it when you
[create the Secret](#1-create-the-studio-secrets-secret). Override
`app.initialAdmin.password` to read from a different Secret.

Renders `INITIAL_ADMIN_EMAIL` and `INITIAL_ADMIN_PASSWORD` on the Studio App
container only.

- **The password is a bootstrap value.** The admin must choose a new one on first
  login; rotate or remove the Secret key afterwards. To remove it, first set
  `app.initialAdmin.email` to `""` and run `helm upgrade`, and only then delete
  the key. While `email` is set, the app pod references the password key, and
  deleting it first leaves the pod in `CreateContainerConfigError`.
- **`email` is the switch.** Empty (the default) renders neither variable, so the
  Secret key need not exist. Leave it empty on an install that already has an
  admin; set it on a fresh one, or nobody can log in.
- The account is created only if absent, and is marked in the database, so changing
  its email later does not spawn a second one.
- An email without an `@` is rejected at install time.

## Ingress Host Configuration

**Single-host install (recommended):** set one value and the Studio app
and Rasa Pro model-service ingresses — plus every derived URL
(`RASA_MODEL_SERVER_BASE_URL`, `WEB_CLIENT_URL`) — resolve from it:

```yaml
global:
  ingressHost: studio.example.com
```

**Split-host install** (model service on its own hostname): leave
`global.ingressHost` unset — it overrides per-host values when set — and
configure hosts individually:

```yaml
app:
  ingress:
    hostName: studio.example.com         # Studio app
rasaPro:
  ingress:
    hostName: models.example.com         # model service and builder
```

The ingress paths (`/modelservice` and `/builderservice`) are fixed by the chart.

Host resolution is two-level: `global.ingressHost` wins when set; otherwise
each ingress uses its own host (`app.ingress.hostName`,
`rasaPro.ingress.hostName`). The Rasa Pro ingress is off by default
(`rasaPro.ingress.enabled=false`): Studio reaches Rasa Pro in-cluster. When you
enable it, the render fails if no host resolves, because a hostless ingress would
match every hostname and expose the builder routes. The Studio app
needs a host even with `app.ingress.enabled=false`: Better Auth, the Rasa Pro
token issuer and the browser URLs are built from it, so the render fails
without one.

## Database Configuration

Studio requires a PostgreSQL database for the app services.

### Database Configuration

The `config.database` section defines the database connection settings used by the Studio app:

```yaml
config:
  database:
    host: "postgres.example.com"
    port: "5432"
    username: "studio_user"
    password:
      secretName: "studio-secrets"
      secretKey: "DATABASE_PASSWORD"
    databaseName: "studio"
```

### Using Secrets for Sensitive Values

Database credentials can be provided as plain values or secret references:

**Host from secret:**
```yaml
config:
  database:
    host:
      secretName: "my-db-secret"
      secretKey: "DB_HOST"
```

**Username from secret:**
```yaml
config:
  database:
    username:
      secretName: "my-db-secret"
      secretKey: "DB_USERNAME"
```

**App database name from secret:**
```yaml
config:
  database:
    databaseName:
      secretName: "my-db-secret"
      secretKey: "DB_NAME"
```

**Password (always from secret):**
```yaml
config:
  database:
    password:
      secretName: "studio-secrets"
      secretKey: "DATABASE_PASSWORD"
```

### AWS RDS IAM Authentication

For AWS RDS with IAM authentication, configure the following:

```yaml
config:
  database:
    host: "mydb.123456789012.us-east-1.rds.amazonaws.com"
    port: "5432"
    username: "studio_user"
    useAwsIamAuth: "true"
    awsRegion: "us-east-1"
    iamDbUsername: "iam_db_user"
    databaseName: "studio"
```

**Note:** When `useAwsIamAuth` is set to `"true"`, the password field is not required as authentication is handled via IAM.

## Rasa Pro

Studio renders Rasa Pro itself, as the `rasaPro` workload. There is no subchart
to fetch. It is on by default:

```yaml
rasaPro:
  enabled: true
```

When `rasaPro.enabled: true`, the chart configures Rasa Pro to:
- Start the combined builder service, `python -m rasa.combined_builder_service`, on port `8000`
- Read the license and OpenAI API key from `studio-secrets` (`rasaPro.license`, `rasaPro.openaiApiKey`)
- Read `STUDIO_EVENTS_CLIENT_SECRET` from `app.previewEventsSecret`, the same key the app reads, so preview bots can send events to Studio
- Expose the model server at `/modelservice` and the builder at `/builderservice` on the ingress host, only when `rasaPro.ingress.enabled=true` (off by default)
- Use `/modelservice/health` for the startup, liveness and readiness probes on port `8000`
- Set `RASA_MODEL_SERVER_BASE_URL` and `CORS_ORIGINS` in the container env, derived from `config.connectionType`, the ingress host, and `/modelservice`
- Set `STUDIO_AUTH_URL` (in-cluster Studio app service URL) the same way, so the model service can introspect Studio sessions for authentication
- Set `STUDIO_TOKEN_ISSUER` to `<Studio URL>/api/auth`, the issuer of the tokens that Studio sends to Rasa Pro
- Set `RASA_PRO_URL` on the app to the in-cluster Rasa Pro service URL, without a path. The Studio backend forwards browser calls under `/api/rasa` to its `/modelservice` and `/builderservice`
- Set `window.RASA_PRO_ENABLED` on the web client to `"true"`, which turns on the features that need Rasa Pro
- Run one replica with a `Recreate` update strategy. `rasaPro.replicaCount` must be `0` (paused) or `1`; any other value fails the render

Every object is named `<fullname>-rasa-pro`, for example `my-release-studio-rasa-pro`.
The PersistentVolumeClaim keeps its name, `rasa-pro-data-pvc-<namespace>`.

> **Note:** the `rasa:` values key from 2.x and 3.0.0 release candidates was replaced
> by `rasaPro:`. A leftover `rasa:` block fails the render with a pointer to the
> key table in [MIGRATION.md](MIGRATION.md).

When `rasaPro.enabled: false` and the combined builder service runs elsewhere, set its root URL, without a path, as `RASA_PRO_URL` in `app.env`. The Studio backend forwards browser calls to it, so it must be reachable from the app pod. The chart sets `window.RASA_PRO_ENABLED` to `"true"` when the app has a non-empty `RASA_PRO_URL`:

```yaml
app:
  env:
    - name: RASA_PRO_URL
      value: "http://rasa-pro.rasa.svc.cluster.local:8000"
```

Studio does not read `MS_API_URL` or `COPILOT_API_URL`. When `app.env` declares `RASA_PRO_URL`, the chart does not set it itself. `app.webClient.config.RASA_PRO_ENABLED` overrides the flag.

Set these on the external Rasa Pro, as the chart does on the bundled one:

- `STUDIO_EVENTS_CLIENT_SECRET`: the same value as in `studio-secrets`
- `STUDIO_TOKEN_ISSUER`: `<Studio URL>/api/auth`, for example `https://studio.example.com/api/auth`
- `STUDIO_AUTH_URL`: a Studio app URL that Rasa Pro can reach

### The builder

The builder routes (`/builderservice`) are what Copilot uses to create, train
and evaluate agents. They are served by the same combined builder service as
`/modelservice`.

> **Builder authentication needs Rasa Pro 3.23.0rc1 or later.** From that
> version the builder routes require a Studio-issued token. Older images that
> ship the combined service (such as `3.23.0.dev3`) have no builder login check:
> anyone who can reach `/builderservice` can read and change every agent. With
> such an image, keep `rasaPro.ingress.enabled=false` (the default).

- **Image.** The combined service needs a Rasa Pro image that contains
  `rasa.combined_builder_service`. The default is `3.23.0-mantle-lite`.
- **A host is needed.** With the Rasa Pro ingress enabled, the render fails
  unless `global.ingressHost` or `rasaPro.ingress.hostName` is set.
- **No catch-all path.** Never add `/` to the model service ingress. The
  combined service also serves `/webhooks/...`, `/inspector.io` and
  `/swagger...` at the root, with no login check.
- **Storage.** The builder keeps one git repository per agent and the Copilot
  history under `/app/working-data`, an `emptyDir` by default. That survives a
  container restart but not a pod replacement (such as a `helm upgrade`), so
  turn on `rasaPro.persistence` — see [Model Storage](#model-storage).
- **Environment.** The builder has no settings of its own. It reads the licence
  and model key the model service already has. The browser reaches it through
  Studio's `/api/rasa/builder-service` proxy, or directly when the Rasa Pro
  ingress is enabled; then the chart's `CORS_ORIGINS` applies to it too. Keep `STUDIO_AUTH_URL` set: without it every protected model service
  route answers 503, and Copilot cannot train or deploy.

### Rasa Pro Model Service Environment Variables

The following environment variables can be configured on the Rasa Pro model server container via `rasaPro.env`:

| Variable | Description | Default |
|----------|-------------|---------|
| `MAX_PARALLEL_TRAININGS` | Maximum number of parallel model trainings the model service will run simultaneously | `10` |
| `MAX_PARALLEL_BOT_RUNS` | Maximum number of parallel bot conversations the model service will handle simultaneously | `10` |
| `RASA_REMOTE_STORAGE` | Cloud storage backend where trained models are uploaded — `aws`, `gcs` or `azure`. Unset means models stay on local disk. See [Model Storage](#model-storage). | `None` |

`rasaPro.env` is **appended** after the three variables the chart sets itself: `RASA_LICENSE` (from `rasaPro.license`), `OPENAI_API_KEY` (from `rasaPro.openaiApiKey`) and `STUDIO_EVENTS_CLIENT_SECRET` (from `app.previewEventsSecret`). Re-declaring any of those in `rasaPro.env` fails the render. To source them from a different Secret, change `rasaPro.license` / `rasaPro.openaiApiKey` / `app.previewEventsSecret`.

```yaml
rasaPro:
  enabled: true
  env:
    - name: MAX_PARALLEL_TRAININGS
      value: "5"
    - name: MAX_PARALLEL_BOT_RUNS
      value: "20"
    - name: RASA_REMOTE_STORAGE
      value: "aws"
```

`rasaPro.envFrom` adds `envFrom` sources. To override `RASA_MODEL_SERVER_BASE_URL`, `CORS_ORIGINS`, `STUDIO_AUTH_URL` or `STUDIO_TOKEN_ISSUER`, set the same name in `rasaPro.env`: it replaces the chart's entry. `envFrom` cannot override them, because container `env` always wins over `envFrom`.

### Init and extra containers

`rasaPro.initContainers`, `rasaPro.extraContainers`, `rasaPro.extraVolumes` and
`rasaPro.extraVolumeMounts` are rendered verbatim into the pod. Under the
restricted Pod Security Standard (the chart's default) every container you add
must set its own `securityContext` (`runAsNonRoot`, `allowPrivilegeEscalation:
false`, drop `ALL` capabilities, `seccompProfile: RuntimeDefault`), or admission
rejects the pod. See `ci/rasa-pro-sidecar-values.yaml` for a working example.

### Studio App Model Service Environment Variables

The following environment variables control how Studio App polls and manages the Rasa Pro model service, configurable via `app.env`:

| Variable | Description | Default |
|----------|-------------|---------|
| `MODEL_INACTIVE_AFTER_MS` | Time (ms) after which an unused model is marked as inactive | `3600000` (1 hour) |

Example:

```yaml
app:
  env:
    - name: MODEL_INACTIVE_AFTER_MS
      value: "600000"
```

## Model Storage

> **Warning:** the default (`rasaPro.persistence.create: false`) stores models on an
> `emptyDir`, which is lost when the pod is replaced. For production, set
> `rasaPro.persistence.create: true` with a `storageClassName` (see
> [Option 1](#option-1--persistentvolumeclaim)), or use remote storage. Upgrading
> an existing install? See
> [MIGRATION.md](MIGRATION.md#2-keep-the-rasa-pro-volume).

The model service writes trained models to `/app/working-data` inside its
container. By default the chart mounts an `emptyDir` there. It survives
container restarts, but is lost when the pod is replaced: every `helm upgrade`
that changes the pod, rescheduling, or node loss.

The `emptyDir` has no size cap by default, so it can fill the node's disk and
get the pod evicted. Set `rasaPro.persistence.emptyDir.sizeLimit` (for example
`10Gi`) to cap it. If you mount your own volume at `/app/working-data` through
`rasaPro.extraVolumeMounts`, the chart adds no `emptyDir`.

Pick one of the two options below before going to production:

| Option | Survives container restart | Survives pod replacement | Good for |
|--------|------------------|--------------------|----------|
| `emptyDir` (default) | ✅ | ❌ | Trying Studio out; retraining is cheap |
| `rasaPro.persistence` — a PersistentVolumeClaim | ✅ | depends on the StorageClass | Single-cluster installs |
| `RASA_REMOTE_STORAGE` — object storage | ✅ | ✅ | Production, multi-cluster, disaster recovery |

The two are not exclusive. Remote storage preserves trained models only. The
builder keeps agent repositories and Copilot history in `/app/working-data`,
which only `rasaPro.persistence` preserves (see Option 1).

### Option 1 — PersistentVolumeClaim

```yaml
rasaPro:
  persistence:
    create: true
    storageClassName: "gp3"   # required once create is true
    storageRequests: 5Gi
```

This creates a `ReadWriteOnce` PVC named `rasa-pro-data-pvc-<namespace>` and
mounts it at `/app/working-data`.

| Value | Default | Description |
|-------|---------|-------------|
| `rasaPro.persistence.create` | `false` | Create the claim and mount it instead of the default `emptyDir`. |
| `rasaPro.persistence.storageClassName` | _unset_ | **Required when `create` is true** — the render fails without it. Use `""` to bind a classless PersistentVolume. |
| `rasaPro.persistence.storageRequests` | `1Gi` | Size requested by the claim. |
| `rasaPro.podSecurityContext.fsGroup` | `1001` | Group that owns the mounted volume. Must match the image's uid or the model service cannot write. |

Constraints worth knowing before you enable it:

- **Always name the StorageClass.** Leaving it unset makes Kubernetes substitute
  the cluster default at admission. The chart then renders the field as empty on
  the next upgrade, Kubernetes treats it as an immutable field, and **every later
  `helm upgrade` fails**. Installs still work, which is what makes this one hard
  to spot.
- **One release per namespace.** The PVC name is derived from the namespace, not
  the release, so two Studio releases in one namespace collide.
- **`ReadWriteOnce` only.** The claim cannot be shared, which fits the
  single-replica `Recreate` strategy.
- **Changing the mount path.** Set `RASA_MODEL_SERVER_BASE_DIRECTORY` on the
  model service container to move the working directory off `working-data`. The
  chart mounts `/app/working-data`, so changing one without the other detaches
  the volume from where models are written.

### Option 2 — Remote storage

Set `RASA_REMOTE_STORAGE` to `aws`, `gcs` or `azure` and the model service
uploads every trained model to that bucket and downloads it back on demand.

> **All of these go in `rasaPro.env`.** It is appended after the chart-owned
> `RASA_LICENSE` and `OPENAI_API_KEY`, so there is nothing to re-declare. See
> [Rasa Pro Model Service Environment Variables](#rasa-pro-model-service-environment-variables).

> **Never use `value:` for a credential.** Anything inlined there is stored in
> the Helm release history, where every past revision keeps its own copy. Use
> `valueFrom.secretKeyRef` and add the key to `studio-secrets`.

#### Amazon S3

| Variable | Description |
|----------|-------------|
| `RASA_REMOTE_STORAGE` | `aws` |
| `BUCKET_NAME` | Target S3 bucket. |
| `AWS_DEFAULT_REGION` | Region the bucket lives in. |

The bucket policy needs `s3:PutObject`, `s3:GetObject` and `s3:ListBucket` on
both `arn:aws:s3:::<bucket>` and `arn:aws:s3:::<bucket>/*`.

Then pick **one** authentication mode.

**Mode A — IAM Roles for Service Accounts (recommended on EKS).** Annotate the
model service's ServiceAccount; no AWS credentials go anywhere near the chart:

```yaml
rasaPro:
  serviceAccount:
    create: true
    annotations:
      eks.amazonaws.com/role-arn: "arn:aws:iam::<account-id>:role/<role-name>"
  env:
    - name: RASA_REMOTE_STORAGE
      value: "aws"
    - name: BUCKET_NAME
      value: "my-studio-models"
    - name: AWS_DEFAULT_REGION
      value: "eu-central-1"
```

The EKS pod identity webhook sees that annotation and injects `AWS_ROLE_ARN`,
`AWS_WEB_IDENTITY_TOKEN_FILE` and `AWS_STS_REGIONAL_ENDPOINTS` into the
container, along with the projected token volume. **Do not set those three
yourself** — the webhook owns them.

> **Note:** the chart sets `rasaPro.automountServiceAccountToken: false`. That does
> not break IRSA. The webhook mounts its own `aws-iam-token` projected volume,
> which is independent of the Kubernetes API token.

Where that webhook does not run (a self-managed cluster with an external OIDC
provider, for example), set the variables by hand **and** mount the token
yourself. Setting only the variables points the SDK at a token file that does
not exist:

```yaml
rasaPro:
  extraVolumes:
    - name: aws-iam-token
      projected:
        sources:
          - serviceAccountToken:
              audience: sts.amazonaws.com
              expirationSeconds: 86400
              path: token
  extraVolumeMounts:
    - name: aws-iam-token
      mountPath: /var/run/secrets/eks.amazonaws.com/serviceaccount
      readOnly: true
  env:
    - name: AWS_ROLE_ARN
      value: "arn:aws:iam::<account-id>:role/<role-name>"
    - name: AWS_WEB_IDENTITY_TOKEN_FILE
      value: "/var/run/secrets/eks.amazonaws.com/serviceaccount/token"
    - name: AWS_REGION
      value: "eu-central-1"
```

The IAM role's trust policy must accept the `sts.amazonaws.com` audience and the
subject of the service account the pod runs as
(`system:serviceaccount:<namespace>:<service-account-name>`). Carry the
`RASA_REMOTE_STORAGE` and `BUCKET_NAME` entries from above into the same `env`
list.

**Mode B — static access keys.** Use this only where IRSA is unavailable; the
credentials are long-lived and must be rotated by hand.

```yaml
rasaPro:
  env:
    - name: RASA_REMOTE_STORAGE
      value: "aws"
    - name: BUCKET_NAME
      value: "my-studio-models"
    - name: AWS_DEFAULT_REGION
      value: "eu-central-1"
    - name: AWS_ACCESS_KEY_ID
      valueFrom:
        secretKeyRef:
          name: studio-secrets
          key: AWS_ACCESS_KEY_ID
    - name: AWS_SECRET_ACCESS_KEY
      valueFrom:
        secretKeyRef:
          name: studio-secrets
          key: AWS_SECRET_ACCESS_KEY
```

#### Google Cloud Storage

| Variable | Description |
|----------|-------------|
| `RASA_REMOTE_STORAGE` | `gcs` |
| `BUCKET_NAME` | Target GCS bucket. |
| `GOOGLE_APPLICATION_CREDENTIALS` | **Path to a service account key file**, not the key itself. Omit it when using Workload Identity. |

**On GKE with Workload Identity**, bind the Google service account to the
Kubernetes one and set no credentials at all:

```yaml
rasaPro:
  serviceAccount:
    create: true
    annotations:
      iam.gke.io/gcp-service-account: "studio-models@<project>.iam.gserviceaccount.com"
  env:
    - name: RASA_REMOTE_STORAGE
      value: "gcs"
    - name: BUCKET_NAME
      value: "my-studio-models"
```

**Anywhere else**, `GOOGLE_APPLICATION_CREDENTIALS` names a file, so the key has
to be mounted into the container first:

```console
$ kubectl create secret generic studio-gcs-key --from-file=key.json=./sa-key.json
```

```yaml
rasaPro:
  extraVolumes:
    - name: gcs-key
      secret:
        secretName: studio-gcs-key
  extraVolumeMounts:
    - name: gcs-key
      mountPath: /var/secrets/gcs
      readOnly: true
  env:
    - name: RASA_REMOTE_STORAGE
      value: "gcs"
    - name: BUCKET_NAME
      value: "my-studio-models"
    - name: GOOGLE_APPLICATION_CREDENTIALS
      value: "/var/secrets/gcs/key.json"
```

#### Azure Blob Storage

| Variable | Description |
|----------|-------------|
| `RASA_REMOTE_STORAGE` | `azure` |
| `AZURE_CONTAINER` | Target blob container. |
| `AZURE_ACCOUNT_NAME` | Storage account name. |
| `AZURE_ACCOUNT_KEY` | Storage account key — a credential, so read it from a Secret. |

```yaml
rasaPro:
  env:
    - name: RASA_REMOTE_STORAGE
      value: "azure"
    - name: AZURE_CONTAINER
      value: "studio-models"
    - name: AZURE_ACCOUNT_NAME
      value: "mystudiostorage"
    - name: AZURE_ACCOUNT_KEY
      valueFrom:
        secretKeyRef:
          name: studio-secrets
          key: AZURE_ACCOUNT_KEY
```

### Further reading

- [Model Storage](https://rasa.com/docs/reference/integrations/model-storage) —
  the full list of supported backends, their environment variables, and how to
  write a custom `Persistor`.
- [Studio Architecture — Model Storage](https://rasa.com/docs/reference/architecture/studio#model-storage) —
  where the model service keeps models and how `RASA_REMOTE_STORAGE` fits in.

## GitHub App Integration (optional)

To let Studio connect projects to GitHub repositories, create a GitHub App and
provide its credentials. All three values must be set together. Leave them unset
if you do not use GitHub integration.

```yaml
app:
  github:
    appId:
      secretName: "studio-secrets"
      secretKey: "GITHUB_APP_ID"
    installationId:
      secretName: "studio-secrets"
      secretKey: "GITHUB_APP_INSTALLATION_ID"
    privateKey:
      secretName: "studio-secrets"
      secretKey: "GITHUB_APP_PRIVATE_KEY"
```

Add the matching keys to `studio-secrets`. Each entry is an independent secret
reference, so the values may live in one Secret or three — useful when only the
private key is synced from an external secret store.

Renders `GITHUB_APP_ID`, `GITHUB_APP_INSTALLATION_ID` and `GITHUB_APP_PRIVATE_KEY`
on the Studio App container only. Setting some but not all three fails
`helm install`/`helm upgrade`.

### Segment product telemetry

Studio product telemetry is on by default. The published image already includes
the Segment write key. Set `app.telemetry.enabled` to `false` to opt out.
`app.telemetry.userIdEnabled` controls per-user attribution: set it to `false`
for deployments that must not send real user ids (for example a bank or a
works-council requirement). Events then use a shared constant identity.

```yaml
app:
  telemetry:
    enabled: true
    userIdEnabled: false
```

| Value | Variable | Description | Default |
|-------|----------|-------------|---------|
| `app.telemetry.enabled` | `STUDIO_TELEMETRY_ENABLED` | Master switch for Segment product telemetry. | `true` |
| `app.telemetry.userIdEnabled` | `STUDIO_USER_ID_TELEMETRY_ENABLED` | When `true`, Segment events use the authenticated user id. When `false`, every event uses a shared constant identity instead of a real user id. | `true` |

The chart sets both variables itself, so a custom `app.env` list no longer drops
them. An `app.env` entry with the same name still wins. Studio's older names
(`RASA_TELEMETRY_ENABLED`, `ENABLE_TRACKING`, `USER_ID_TRACKING_ENABLED`) are not
honoured by the chart and lose to the variables above: use `app.telemetry`.

> **Note:** A custom `app.env` list replaces the chart default list wholesale.
> Keep the default entries you still need (including
> `DELETE_CONVERSATIONS_CRON_EXPRESSION`) when overriding.

### AI tagging

AI tagging has no chart switch. It is available whenever the Studio App has a
Rasa Pro URL (the bundled Rasa Pro, or `RASA_PRO_URL` in `app.env` for an
external one) and that Rasa Pro serves the builder's LLM call. An older Rasa
Pro shows AI tagging as not supported. Live tagging sends sessions to the LLM
only for projects that have a live tag.

The tuning settings have backend defaults and are not chart values. If you ever
need them, set them through `app.env`: `AI_TAGGING_MAX_ATTEMPTS` (default `3`,
tries per batch including the first) and `AI_TAGGING_LIVE_MAX_WAIT_SECONDS`
(default `600`, how long a partial live batch waits before it is sent).

## URL Scheme (`connectionType`)

`config.connectionType` sets the URL **scheme** (`http` or `https`) for all externally visible URLs the chart derives from the ingress host:

- app `BETTER_AUTH_BASE_URL` and `WEB_CLIENT_URL`
- the app-served web client's `API_ENDPOINT`
- the model service `RASA_MODEL_SERVER_BASE_URL`
- `CORS_ORIGINS`
- Rasa Pro's `STUDIO_TOKEN_ISSUER`

The default is `"https"`, which is right whenever clients reach these hosts over TLS, including when TLS ends at the ingress or a load balancer and pods talk plain HTTP inside the cluster (the common setup). Set `"http"` only when nothing in front of Studio terminates TLS, for example on kind, a local cluster or an internal plain-HTTP install:

```yaml
config:
  connectionType: "http"  # default: "https"
```

It does **not** affect in-cluster service-to-service calls — those use in-cluster `http://` service URLs (e.g. Rasa Pro → app at `STUDIO_AUTH_URL`).

### TLS

With `"https"`, better-auth sets the `Secure` flag on session cookies, and Studio refuses token requests that reach the ingress over plain http ([RFC 6749 §3.2](https://datatracker.ietf.org/doc/html/rfc6749#section-3.2)). Studio detects them from `X-Forwarded-Proto`, so:

- Turn on the ingress https redirect, so that a client set up with an `http://` URL fails at the ingress instead of reaching Studio. The redirect cannot stop that first request, so the client secret still crosses the network once. Rotate any secret that a client sent over http. With ingress-nginx:

  ```yaml
  app:
    ingress:
      extraAnnotations:
        nginx.ingress.kubernetes.io/force-ssl-redirect: "true"
  ```

- The ingress must set or overwrite `X-Forwarded-Proto`, never pass through a client-supplied value. ingress-nginx does this by default (keep `use-forwarded-headers` off unless a trusted proxy sits in front of it).
- In-cluster calls between Studio and Rasa Pro stay plain http. Mutual TLS is out of scope. Add a service mesh if you need it.

## Event Ingestion and Kafka

The event-ingestion component consumes Rasa Pro conversation events from a Kafka broker. The chart sets no Kafka variables itself: they apply only when `eventIngestion.mode` is `colocated` or `separate`, and you supply all of them in `eventIngestion.env` (or via `eventIngestion.envFrom` for secrets).

| Variable | What it is | App default | How to set |
| --- | --- | --- | --- |
| **Required** | | | |
| `KAFKA_BROKER_ADDRESS` | Kafka broker address | `localhost:9092` (never works in-cluster) | `env` value |
| **Optional** | | | |
| `KAFKA_TOPIC` | Topic for Rasa Pro assistant events; must match the topic the Rasa Pro producer publishes to | `rasa-events` | `env` value |
| `KAFKA_DLQ_TOPIC` | Topic for unprocessed events | `rasa-events-dlq` | `env` value |
| `KAFKA_GROUP_ID` | Consumer group ID for Studio | `studio` | `env` value |
| `KAFKA_CLIENT_ID` | Kafka client ID | `kafka-python-rasa` | `env` value |
| `KAFKA_SASL_MECHANISM` | SASL mechanism: `plain`, `SCRAM-SHA-256` or `SCRAM-SHA-512` | empty (no SASL) | `env` value |
| `KAFKA_SASL_USERNAME` | SASL username | set when SASL is used | `env` value |
| `KAFKA_SASL_PASSWORD` | SASL password | set when SASL is used | `secretKeyRef` via `env`, or a Secret via `envFrom` |
| `KAFKA_ENABLE_SSL` | Enable TLS | `false` | `env` value |
| `KAFKA_REJECT_UNAUTHORIZED` | Reject untrusted broker certificates | `true` | `env` value |
| `KAFKA_CA_FILE` | Path to the CA certificate | empty | `env` value; mount the file via `eventIngestion.volumes` / `volumeMounts` |
| `KAFKA_CERT_FILE` | Path to the client certificate | empty | `env` value; mount the file via `eventIngestion.volumes` / `volumeMounts` |
| `KAFKA_KEY_FILE` | Path to the client key | empty | `env` value; mount the file via `eventIngestion.volumes` / `volumeMounts` |

Set the topic, DLQ topic and group ID only to override the defaults. Set `KAFKA_SASL_USERNAME` and `KAFKA_SASL_PASSWORD` whenever `KAFKA_SASL_MECHANISM` is set.

Minimal example:

```yaml
eventIngestion:
  mode: colocated
  env:
    - name: KAFKA_BROKER_ADDRESS
      value: "kafka-broker:9092"
```

### SASL Authentication

```yaml
eventIngestion:
  env:
    - name: KAFKA_BROKER_ADDRESS
      value: "kafka.example.com:9092"
    - name: KAFKA_SASL_MECHANISM
      value: "SCRAM-SHA-512"
    - name: KAFKA_SASL_USERNAME
      value: "studio"
    - name: KAFKA_SASL_PASSWORD
      valueFrom:
        secretKeyRef:
          name: studio-secrets
          key: KAFKA_SASL_PASSWORD
    - name: KAFKA_TOPIC
      value: "rasa-events"
    - name: KAFKA_DLQ_TOPIC
      value: "rasa-events-dlq"
    - name: KAFKA_GROUP_ID
      value: "studio"
```

### SSL/TLS

```yaml
eventIngestion:
  env:
    - name: KAFKA_BROKER_ADDRESS
      value: "kafka.example.com:9093"
    - name: KAFKA_TOPIC
      value: "rasa-events"
    - name: KAFKA_DLQ_TOPIC
      value: "rasa-events-dlq"
    - name: KAFKA_GROUP_ID
      value: "studio"
    - name: KAFKA_ENABLE_SSL
      value: "true"
    - name: KAFKA_REJECT_UNAUTHORIZED
      value: "true"
    # Mount custom certificates via eventIngestion.volumes / eventIngestion.volumeMounts
    # then reference the paths below. A certificate file turns TLS on by itself,
    # and the connection then uses the files in place of the system's trusted certificates:
    - name: KAFKA_CA_FILE
      value: "/etc/ssl/kafka/ca.crt"
    - name: KAFKA_CERT_FILE
      value: "/etc/ssl/kafka/tls.crt"
    - name: KAFKA_KEY_FILE
      value: "/etc/ssl/kafka/tls.key"
```

Set `eventIngestion.mode` to `disabled` (default), `colocated`, or `separate`. `disabled` runs no Kafka consumer, and Mantle agents send events to Studio's `/api/events` over HTTP. `colocated` runs the consumer in the app pod; `separate` deploys a dedicated workload. Do not run dual consumers—the chart fails validation when configuration would do so.

> **Note:** Switching `eventIngestion.mode` between `colocated` and `separate` moves Kafka consumption from one Deployment to another. During the rollout the old and new consumers can briefly overlap, or neither may be consuming. Switch in a quiet window, and confirm in the logs and the consumer-group lag that the new consumer is processing before you rely on it.

**Which keys apply when:**

| Applies when | Keys |
| --- | --- |
| Both `colocated` and `separate` | Kafka-related env under `eventIngestion.env` |
| Only `mode: separate` | `replicaCount`, `image`, `resources`, `serviceAccount`, HPA/`autoscaling`, scheduling (`nodeSelector` / `affinity` / `tolerations`) |
| `colocated` (on app) and `separate` (on sibling) | `volumes`, `volumeMounts`, `envFrom`, `extraContainers` |

## Network Policies

The chart ships a default-deny network policy model. Enable it to restrict pod-to-pod traffic:

```yaml
networkPolicy:
  enabled: true
  denyAll: true
```

All policies are named after the release and select only its pods.

| policy | created when | effect |
|---|---|---|
| `deny-all` | `denyAll: true` | drops all ingress and egress |
| `allow-dns-access` | always | UDP/TCP 53 to `dnsNamespace` |
| `kubelet-access` | `nodeCIDR` set | probe traffic from the nodes to the app pods |
| `allow-egress` | `egressPorts` non-empty | outbound to the listed ports |
| `allow-ingress` | `allowIngressFrom` non-empty | inbound from the listed peers |
| `app-allow-rasa-pro`, `rasa-pro-allow-app` | `rasaPro.enabled` | the app to Rasa Pro on `8000`, and Rasa Pro to the app on `app.service.targetPort` |

With `denyAll: true` you **must** set the last three, or Studio cannot reach its database and nothing can reach Studio:

```yaml
networkPolicy:
  enabled: true
  denyAll: true
  nodeCIDR:
    - ipBlock:
        cidr: 10.0.0.0/16        # your node CIDR, for kubelet probes
  egressPorts:
    - { port: 443, protocol: TCP }
    - { port: 80,  protocol: TCP }
    - { port: 5432, protocol: TCP }   # PostgreSQL
    - { port: 9092, protocol: TCP }   # Kafka
  allowIngressFrom:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: ingress-nginx
```

> **Note:** requires a CNI that enforces `NetworkPolicy` (Calico, Cilium, Antrea). Without one, enabling this has no effect.

> **Note:** these policies also select the Rasa Pro pods (they share Studio's selector labels), so Rasa Pro's egress is limited to `networkPolicy.egressPorts`. Rasa Pro needs 443 for LLM providers and licence checks. Probes (kubelet to port `8000`) and ingress to port `8000` are allowed by the chart's `<fullname>-rasa-pro-kubelet-access` and `<fullname>-rasa-pro-allow-ingress` policies.

> **Note:** the app forwards browser calls to Rasa Pro on port `8000`, and Rasa Pro calls the app back on `STUDIO_AUTH_URL` (`app.service.targetPort`, 4000 by default). The `<fullname>-app-allow-rasa-pro` and `<fullname>-rasa-pro-allow-app` policies allow both directions. They add the `Ingress` policy type only when `denyAll`, `nodeCIDR` or `allowIngressFrom` already restricts inbound traffic.

## Database Migration

The app runs a `pre-install,pre-upgrade` Helm hook Job that applies database schema migrations before any pods start. On first install this job creates all tables; on upgrades it applies incremental migrations.

Monitor migration progress:

```console
$ kubectl get jobs
$ kubectl logs job/<release-name>-studio-app-migration
```

**If a migration fails**, the job is preserved for debugging — inspect the logs before retrying:

```console
$ kubectl logs job/<release-name>-studio-app-migration
```

Once you have identified and resolved the root cause, re-run `helm upgrade`. The failed job is automatically cleaned up before the next migration attempt.

Enable `app.migration.waitForIt: true` to make the migration job wait for PostgreSQL to be reachable before running. Useful when the database may not be immediately available at deploy time.

## Upgrading

When upgrading between chart versions, Helm runs the database migration hook automatically before updating the deployments. The `studio-secrets` Secret is not managed by the chart — it persists across upgrades.

To upgrade to a new version:

```console
$ helm upgrade my-release rasa/studio --version <new-version> -f values.yaml
```

Check the [chart changelog](https://github.com/RasaHQ/rasa-helm-charts/releases) for breaking changes before upgrading major versions.

### Upgrading to chart 3.0.0

3.0.0 is a breaking release: the `backend`, `web-client` and standalone
`event-ingestion` Deployments collapse into one `app` Deployment on the unified
`studio` image, bundled Keycloak is replaced by Better Auth, and Rasa Pro is
rendered by this chart as `rasaPro` instead of a subchart. It requires Studio >= 2.0.0.
Some steps happen outside your values file, and with default values the upgrade
deletes the 2.x Rasa Pro volume.

**Read [MIGRATION.md](MIGRATION.md) before you upgrade.**

## Values

| Key | Type | Description | Default |
|-----|------|-------------|---------|
| app.affinity | object | Affinity rules for the app pods. This controls where the pods can be scheduled. Ref: https://kubernetes.io/docs/concepts/scheduling-eviction/assign-pod-node/#affinity-and-anti-affinity | `{}` |
| app.annotations | object | Annotations to add to all Studio App resources. These annotations will be merged with deploymentAnnotations (deploymentAnnotations take precedence if keys conflict). Example:   custom.annotation/key: value Ref: https://kubernetes.io/docs/concepts/overview/working-with-objects/annotations/ | `{}` |
| app.authSecret | object | Secret used by the app to sign sessions and tokens. Must be at least 32 characters long. Stored in a Kubernetes secret. Required. | `{"secretKey":"AUTH_SECRET","secretName":"studio-secrets"}` |
| app.automountServiceAccountToken | bool | Whether the app pod is given a Kubernetes API token at /var/run/secrets/kubernetes.io/serviceaccount. Studio never calls the Kubernetes API, so the token is left out; set it to true if you add a sidecar that needs one. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/configure-service-account/ | `false` |
| app.autoscaling | object | Horizontal Pod Autoscaling configuration. This enables automatic scaling of the app deployment based on metrics. Ref: https://kubernetes.io/docs/tasks/run-application/horizontal-pod-autoscale/ | `{"enabled":false,"maxReplicas":100,"minReplicas":1,"targetCPUUtilizationPercentage":80}` |
| app.autoscaling.enabled | bool | Whether to enable horizontal pod autoscaling. | `false` |
| app.autoscaling.maxReplicas | int | Maximum number of replicas. | `100` |
| app.autoscaling.minReplicas | int | Minimum number of replicas. | `1` |
| app.autoscaling.targetCPUUtilizationPercentage | int | Target CPU utilization percentage. The HPA will scale the deployment to maintain this CPU utilization. Ref: https://kubernetes.io/docs/tasks/run-application/horizontal-pod-autoscale/#algorithm-details | `80` |
| app.encryptionKey | object | Key that encrypts the secrets Studio stores. 32 bytes, base64url, no padding. It must never change. Stored in a Kubernetes secret. Required. | `{"secretKey":"STUDIO_ENCRYPTION_KEY","secretName":"studio-secrets"}` |
| app.env | list | Extra environment variables for the Studio App container, in native Kubernetes EnvVar format (name + value or valueFrom). NOTE: a user-supplied list REPLACES this default list wholesale (Helm does not merge lists) — copy the default entries you want to keep. NOTE: With rasaPro.enabled the chart sets RASA_PRO_URL. For an external Rasa Pro, set RASA_PRO_URL here, to its root URL without a path. NOTE: Do not set STUDIO_ENCRYPTION_KEY or STUDIO_EVENTS_CLIENT_SECRET here: the render fails. Use app.encryptionKey and app.previewEventsSecret. Example:   - name: MY_VAR     value: "my-value"   - name: MY_SECRET_VAR     valueFrom:       secretKeyRef:         name: my-secret         key: MY_SECRET_KEY | `[{"name":"DELETE_CONVERSATIONS_CRON_EXPRESSION","value":"0 * * * *"}]` |
| app.envFrom | list | Additional environment variables from ConfigMap or Secret. These will be mounted as environment variables in the container. Example: - configMapRef:     name: my-configmap - secretRef:     name: my-secret Ref: https://kubernetes.io/docs/tasks/configure-pod-container/configure-pod-configmap/#configure-all-key-value-pairs-in-a-configmap-as-container-environment-variables | `[]` |
| app.extraContainers | list | Additional containers to run alongside the main Studio App container. These containers will be part of the same pod and share the pod's network namespace. Example: - name: sidecar   image: busybox   command: ["sh", "-c", "while true; do echo 'Sidecar running'; sleep 30; done"] Ref: https://kubernetes.io/docs/concepts/workloads/pods/#how-pods-manage-multiple-containers | `[]` |
| app.github | object | Optional GitHub App credentials, letting Studio connect projects to GitHub repositories. Three secret references — `appId`, `installationId`, `privateKey` — each a `secretName` + `secretKey` pair, so they may live in one Secret or three. All three or none; a partial block is rejected by the schema. | `{}` |
| app.image | object | Container image settings for the app service. This section defines the container image settings for the app service. Ref: https://kubernetes.io/docs/concepts/containers/images/ | `{"name":"studio","pullPolicy":"IfNotPresent"}` |
| app.image.name | string | Unified Studio container image (API + web client + optional co-located ingestion). Chart 3.0.0 requires this image (Studio ≥ 2.0.0). Formerly studio-backend. | `"studio"` |
| app.image.pullPolicy | string | Container image pull policy. Valid values: Always, IfNotPresent, Never Always: Always pull the image IfNotPresent: Only pull if not present locally Never: Never pull the image Ref: https://kubernetes.io/docs/concepts/containers/images/#image-pull-policy | `"IfNotPresent"` |
| app.ingress | object | How the app service is exposed externally. Ref: https://kubernetes.io/docs/concepts/services-networking/ingress/ | `{"className":"","enabled":true,"extraAnnotations":{},"labels":{},"tls":[]}` |
| app.ingress.className | string | Ingress class name. This should match your cluster's ingress controller. Ref: https://kubernetes.io/docs/concepts/services-networking/ingress/#ingress-class | `""` |
| app.ingress.enabled | bool | Whether to create an ingress resource. | `true` |
| app.ingress.extraAnnotations | object | Additional annotations for the ingress resource. Example:   kubernetes.io/ingress.class: nginx   cert-manager.io/cluster-issuer: letsencrypt-prod Ref: https://kubernetes.io/docs/concepts/overview/working-with-objects/annotations/ | `{}` |
| app.ingress.labels | object | Labels to add to the ingress resource. Ref: https://kubernetes.io/docs/concepts/overview/working-with-objects/labels/ | `{}` |
| app.ingress.tls | list | TLS configuration for the ingress. Example: - secretName: chart-example-tls   hosts:     - chart-example.local | `[]` |
| app.initialAdmin | object | Initial admin user. A fresh install has no users and every later account is invited by an admin, so the first one comes from here. Created by the backend on startup, ignored once it exists. | `{"email":"","password":{"secretKey":"INITIAL_ADMIN_PASSWORD","secretName":"studio-secrets"}}` |
| app.initialAdmin.email | string | Email of the initial admin. The only value a fresh install needs. Empty (default) skips creation — correct when an admin already exists. | `""` |
| app.initialAdmin.password | object | Secret holding the bootstrap password. Read only when `email` is set. The admin must choose a new password on first login. | `{"secretKey":"INITIAL_ADMIN_PASSWORD","secretName":"studio-secrets"}` |
| app.livenessProbe | object | Liveness probe configuration. This determines if the container is alive and functioning. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/ | `{"enabled":true,"failureThreshold":6,"httpGet":{"path":"/api/health","port":4000,"scheme":"HTTP"},"initialDelaySeconds":15,"periodSeconds":15,"successThreshold":1,"timeoutSeconds":5}` |
| app.livenessProbe.enabled | bool | Whether to enable the liveness probe. | `true` |
| app.livenessProbe.failureThreshold | int | Number of failures before the container is considered unhealthy. | `6` |
| app.livenessProbe.httpGet | object | HTTP GET probe configuration. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/#define-a-liveness-command | `{"path":"/api/health","port":4000,"scheme":"HTTP"}` |
| app.livenessProbe.httpGet.path | string | Path to check for liveness. | `"/api/health"` |
| app.livenessProbe.httpGet.port | int | Port to check for liveness. | `4000` |
| app.livenessProbe.httpGet.scheme | string | Protocol to use for the check. | `"HTTP"` |
| app.livenessProbe.initialDelaySeconds | int | Number of seconds to wait before starting probe. | `15` |
| app.livenessProbe.periodSeconds | int | How often to perform the probe. | `15` |
| app.livenessProbe.successThreshold | int | Minimum consecutive successes for the probe to be considered successful. | `1` |
| app.livenessProbe.timeoutSeconds | int | Number of seconds after which the probe times out. | `5` |
| app.migration | object | Database migration job configuration. This section controls the database schema migration process. Ref: https://kubernetes.io/docs/concepts/workloads/controllers/job/ | `{"activeDeadlineSeconds":900,"affinity":{},"annotations":{},"automountServiceAccountToken":false,"backoffLimit":3,"enabled":true,"env":[],"image":{"name":"studio","pullPolicy":"IfNotPresent"},"nodeSelector":{},"podAnnotations":{},"podSecurityContext":{"enabled":true},"securityContext":{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"enabled":true,"runAsNonRoot":true,"seccompProfile":{"type":"RuntimeDefault"}},"serviceAccount":{"annotations":{},"create":false,"name":""},"tolerations":[],"waitForIt":false,"waitForItContainer":{"image":"postgres:18.6","securityContext":{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"enabled":true,"runAsNonRoot":true,"runAsUser":999,"seccompProfile":{"type":"RuntimeDefault"}}}}` |
| app.migration.activeDeadlineSeconds | int | Hard wall-clock bound for the migration Job; size it to your worst-case migration duration. | `900` |
| app.migration.affinity | object | Affinity rules for the migration job. This controls where the job can be scheduled. Ref: https://kubernetes.io/docs/concepts/scheduling-eviction/assign-pod-node/#affinity-and-anti-affinity | `{}` |
| app.migration.annotations | object | Annotations to add to the migration job resource. These annotations will be merged with deploymentAnnotations and helm hook annotations (helm hooks take precedence). Example:   custom.annotation/key: value Ref: https://kubernetes.io/docs/concepts/overview/working-with-objects/annotations/ | `{}` |
| app.migration.automountServiceAccountToken | bool | Whether the migration Job pod is given a Kubernetes API token. The migration only talks to PostgreSQL. | `false` |
| app.migration.backoffLimit | int | Number of retries before the migration Job is marked failed. | `3` |
| app.migration.enabled | bool | Whether to enable the database migration job. Set to false if you want to handle migrations manually. | `true` |
| app.migration.env | list | Extra environment variables for the migration job container, in native Kubernetes EnvVar format (name + value or valueFrom). NOTE: a user-supplied list REPLACES this default list wholesale (Helm does not merge lists) — copy the default entries you want to keep. | `[]` |
| app.migration.image | object | Image configuration for the migration job. | `{"name":"studio","pullPolicy":"IfNotPresent"}` |
| app.migration.image.name | string | Uses the same unified studio image with STUDIO_ROLE=migration. | `"studio"` |
| app.migration.image.pullPolicy | string | Container image pull policy. | `"IfNotPresent"` |
| app.migration.nodeSelector | object | Which nodes the migration job can run on. Ref: https://kubernetes.io/docs/concepts/scheduling-eviction/assign-pod-node/#nodeselector | `{}` |
| app.migration.podAnnotations | object | Annotations to add to the migration job pod. Example:   custom.annotation/key: value Ref: https://kubernetes.io/docs/concepts/overview/working-with-objects/annotations/ | `{}` |
| app.migration.podSecurityContext | object | Security settings for the entire migration job pod. The restricted Pod Security Standard is already satisfied by the container-level contexts, so the pod-level equivalents are left commented out, matching the other Studio components. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/security-context/ | `{"enabled":true}` |
| app.migration.podSecurityContext.enabled | bool | Whether to enable the pod security context. | `true` |
| app.migration.securityContext | object | Security settings for the migration container. The waitForIt init container has its own context under app.migration.waitForItContainer.securityContext. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/security-context/ | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"enabled":true,"runAsNonRoot":true,"seccompProfile":{"type":"RuntimeDefault"}}` |
| app.migration.securityContext.allowPrivilegeEscalation | bool | Whether to allow privilege escalation. | `false` |
| app.migration.securityContext.capabilities | object | Linux capabilities configuration. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/security-context/#set-capabilities-for-a-container | `{"drop":["ALL"]}` |
| app.migration.securityContext.capabilities.drop | list | Capabilities to drop from the container. | `["ALL"]` |
| app.migration.securityContext.enabled | bool | Whether to enable the security context. | `true` |
| app.migration.securityContext.runAsNonRoot | bool | Whether to run the container as a non-root user. | `true` |
| app.migration.securityContext.seccompProfile | object | Seccomp profile configuration. Kept active because the restricted Pod Security Standard requires a seccomp profile, and the pod-level one above is commented out. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/security-context/#set-the-seccomp-profile-for-a-container | `{"type":"RuntimeDefault"}` |
| app.migration.securityContext.seccompProfile.type | string | Seccomp profile type. | `"RuntimeDefault"` |
| app.migration.serviceAccount | object | Kubernetes service account used by the migration job pod. | `{"annotations":{},"create":false,"name":""}` |
| app.migration.serviceAccount.annotations | object | Annotations to add to the service account. | `{}` |
| app.migration.serviceAccount.create | bool | Whether to create a new service account. | `false` |
| app.migration.serviceAccount.name | string | Name of the service account to use. If not set and create is true, a name is generated using the fullname + "-db-migration" suffix. | `""` |
| app.migration.tolerations | list | Tolerations for the migration job. This allows the job to run on nodes with matching taints. Ref: https://kubernetes.io/docs/concepts/scheduling-eviction/taint-and-toleration/ | `[]` |
| app.migration.waitForIt | bool | Whether to wait for the database to be ready before running migrations. | `false` |
| app.migration.waitForItContainer | object | Configuration for the wait-for-it container. | `{"image":"postgres:18.6","securityContext":{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"enabled":true,"runAsNonRoot":true,"runAsUser":999,"seccompProfile":{"type":"RuntimeDefault"}}}` |
| app.migration.waitForItContainer.image | string | Image used by the waitForIt init container. Only `pg_isready` is invoked from it, so this version does not need to match the database server version. | `"postgres:18.6"` |
| app.migration.waitForItContainer.securityContext | object | Security settings for the waitForIt init container. Defaults satisfy the restricted Pod Security Standard. NOTE: `runAsUser` is required because this image is configured to run as root; 999 is its built-in `postgres` user. Adjust it if you point `image` at a different waitForIt image. Ref: https://kubernetes.io/docs/concepts/security/pod-security-standards/#restricted | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"enabled":true,"runAsNonRoot":true,"runAsUser":999,"seccompProfile":{"type":"RuntimeDefault"}}` |
| app.migration.waitForItContainer.securityContext.allowPrivilegeEscalation | bool | Whether to allow privilege escalation. | `false` |
| app.migration.waitForItContainer.securityContext.capabilities | object | Linux capabilities configuration. | `{"drop":["ALL"]}` |
| app.migration.waitForItContainer.securityContext.capabilities.drop | list | Capabilities to drop from the container. | `["ALL"]` |
| app.migration.waitForItContainer.securityContext.enabled | bool | Whether to enable the security context. | `true` |
| app.migration.waitForItContainer.securityContext.runAsNonRoot | bool | Whether to run the container as a non-root user. | `true` |
| app.migration.waitForItContainer.securityContext.runAsUser | int | User ID to run the container as. | `999` |
| app.migration.waitForItContainer.securityContext.seccompProfile | object | Seccomp profile configuration. | `{"type":"RuntimeDefault"}` |
| app.migration.waitForItContainer.securityContext.seccompProfile.type | string | Seccomp profile type. | `"RuntimeDefault"` |
| app.nodeSelector | object | Which nodes the app pods can run on. Ref: https://kubernetes.io/docs/concepts/scheduling-eviction/assign-pod-node/#nodeselector | `{}` |
| app.podAnnotations | object | Annotations to add to the app pod. Example:   container.apparmor.security.beta.kubernetes.io/studio-app: runtime/default Ref: https://kubernetes.io/docs/concepts/overview/working-with-objects/annotations/ | `{}` |
| app.podSecurityContext | object | Security settings for the entire pod. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/security-context/ | `{"enabled":true}` |
| app.podSecurityContext.enabled | bool | Whether to enable the pod security context. | `true` |
| app.previewEventsSecret | object | Secret that preview bots in Rasa Pro use to send events to Studio. `rsc_` plus random characters. The app and Rasa Pro read the same key. Required. | `{"secretKey":"STUDIO_EVENTS_CLIENT_SECRET","secretName":"studio-secrets"}` |
| app.readinessProbe | object | Readiness probe configuration. This determines if the container is ready to receive traffic. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/ | `{"enabled":true,"failureThreshold":6,"httpGet":{"path":"/api/health","port":4000,"scheme":"HTTP"},"initialDelaySeconds":15,"periodSeconds":15,"successThreshold":1,"timeoutSeconds":5}` |
| app.readinessProbe.enabled | bool | Whether to enable the readiness probe. | `true` |
| app.readinessProbe.failureThreshold | int | Number of failures before the container is considered not ready. | `6` |
| app.readinessProbe.httpGet | object | HTTP GET probe configuration. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/#define-a-readiness-probe | `{"path":"/api/health","port":4000,"scheme":"HTTP"}` |
| app.readinessProbe.httpGet.path | string | Path to check for readiness. | `"/api/health"` |
| app.readinessProbe.httpGet.port | int | Port to check for readiness. | `4000` |
| app.readinessProbe.httpGet.scheme | string | Protocol to use for the check. | `"HTTP"` |
| app.readinessProbe.initialDelaySeconds | int | Number of seconds to wait before starting probe. | `15` |
| app.readinessProbe.periodSeconds | int | How often to perform the probe. | `15` |
| app.readinessProbe.successThreshold | int | Minimum consecutive successes for the probe to be considered successful. | `1` |
| app.readinessProbe.timeoutSeconds | int | Number of seconds after which the probe times out. | `5` |
| app.replicaCount | int | Number of replicas for the Studio App deployment. Increase this value for high availability and better load distribution. Ref: https://kubernetes.io/docs/concepts/workloads/controllers/deployment/#replicas | `1` |
| app.resources | object | Resource limits and requests for Studio App. This controls the compute resources allocated to the app container. Ref: https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/ | `{}` |
| app.securityContext | object | Security settings for the app container. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/security-context/ | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"enabled":true,"runAsNonRoot":true,"seccompProfile":{"type":"RuntimeDefault"}}` |
| app.securityContext.allowPrivilegeEscalation | bool | Whether to allow privilege escalation. | `false` |
| app.securityContext.capabilities | object | Linux capabilities configuration. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/security-context/#set-capabilities-for-a-container | `{"drop":["ALL"]}` |
| app.securityContext.capabilities.drop | list | Capabilities to drop from the container. | `["ALL"]` |
| app.securityContext.enabled | bool | Whether to enable the security context. | `true` |
| app.securityContext.runAsNonRoot | bool | Whether to run the container as a non-root user. | `true` |
| app.securityContext.seccompProfile | object | Seccomp profile configuration. Kept active because the restricted Pod Security Standard requires a seccomp profile, and the pod-level one above is commented out. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/security-context/#set-the-seccomp-profile-for-a-container | `{"type":"RuntimeDefault"}` |
| app.securityContext.seccompProfile.type | string | Seccomp profile type. | `"RuntimeDefault"` |
| app.service | object | How the app service is exposed within the cluster. Ref: https://kubernetes.io/docs/concepts/services-networking/service/ | `{"port":80,"targetPort":4000,"type":"ClusterIP"}` |
| app.service.port | int | Port number for the service. | `80` |
| app.service.targetPort | int | Target port in the container. This should match the port your application listens on. | `4000` |
| app.service.type | string | Type of Kubernetes service. Valid values: ClusterIP, NodePort, LoadBalancer Ref: https://kubernetes.io/docs/concepts/services-networking/service/#publishing-services-service-types | `"ClusterIP"` |
| app.serviceAccount | object | Kubernetes service account used by the app pod. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/configure-service-account/ | `{"annotations":{},"create":false,"name":""}` |
| app.serviceAccount.annotations | object | Annotations to add to the service account. Useful for cloud provider specific configurations. | `{}` |
| app.serviceAccount.create | bool | Whether to create a new service account. | `false` |
| app.serviceAccount.name | string | Name of the service account to use. If not set and create is true, a name is generated using the fullname template. | `""` |
| app.telemetry | object | Segment product telemetry on the Studio App. Rendered as `STUDIO_TELEMETRY_ENABLED` and `STUDIO_USER_ID_TELEMETRY_ENABLED`, so they survive a custom `app.env` list. An `app.env` entry with the same name wins. | `{"enabled":true,"userIdEnabled":true}` |
| app.telemetry.enabled | bool | Master switch for Segment product telemetry. The published image includes the write key. Set to `false` to opt out. | `true` |
| app.telemetry.userIdEnabled | bool | When telemetry is enabled, attribute events to the real user id. Set to `false` for deployments that must not send real user ids (for example a bank or a works-council requirement); events then use a shared constant identity. | `true` |
| app.tolerations | list | Tolerations for the app pods. This allows the pods to run on nodes with matching taints. Ref: https://kubernetes.io/docs/concepts/scheduling-eviction/taint-and-toleration/ | `[]` |
| app.webClient | object | Browser runtime config for the unified app (no separate web-client Deployment). config.js is mounted into the app pod at /usr/src/app/webclient/config.js. | `{"config":{}}` |
| app.webClient.config | object | Feeds browser window.* globals rendered into the config.js ConfigMap mounted at /usr/src/app/webclient/config.js on the app pod. Plain scalar map (KEY: "value") — these are NOT container environment variables and cannot reference secrets (ConfigMap only). Used for feature flags (FEATURE_FLAG_*), RASA_PRO_ENABLED (overrides the flag that turns on the Rasa Pro features), CURRENT_VERSION_NUMBER, etc. | `{}` |
| config.affinity | object | Pod affinity and anti-affinity rules for all deployments. These settings can be overridden by component-specific configurations. | `{}` |
| config.connectionType | string | Define the URL scheme (`http` or `https`) for externally derived URLs (ingress-based WEB_CLIENT_URL, web client API_ENDPOINT, model-service public URLs, CORS_ORIGINS, etc.). Valid values: "http" or "https". Does not change in-cluster http:// service-to-service calls. Set "http" only when nothing in front of Studio terminates TLS (kind, local, internal http). | `"https"` |
| config.database | object | The postgres database instance details for Studio to connect to. This section configures the database connection parameters for Studio. | `{"awsRegion":"","databaseName":"studio","host":null,"iamDbUsername":"","password":{"secretKey":"DATABASE_PASSWORD","secretName":"studio-secrets"},"port":"5432","queryParams":"","useAwsIamAuth":"","username":""}` |
| config.database.awsRegion | string | The AWS region for the database. Needed if you want to use AWS IAM authentication for the database. | `""` |
| config.database.databaseName | string | The database name for Studio app services. This is used by Studio to store its data. Can be specified as a plain string value or as a secret reference. Plain value example: databaseName: "studio" Secret reference example: databaseName:   secretName: "my-secret"   secretKey: "DB_NAME" | `"studio"` |
| config.database.host | string | The database host name or IP address where PostgreSQL is running. No default: you must set this. An unset or empty value is rejected by the schema at install time. Can be a plain string or a secret reference. Plain value example: host: "postgres.example.com" Secret reference example: host:   secretName: "my-secret"   secretKey: "DB_HOST" | `nil` |
| config.database.iamDbUsername | string | The IAM database username for the database. Needed if you want to use AWS IAM authentication for the database. | `""` |
| config.database.password | object | The database password configuration. This references a Kubernetes secret containing the database password. | `{"secretKey":"DATABASE_PASSWORD","secretName":"studio-secrets"}` |
| config.database.port | string | The database port number for PostgreSQL. Default PostgreSQL port is 5432 | `"5432"` |
| config.database.queryParams | string | The database connection URL query parameters. These parameters are used to configure the database connection. Example: "sslmode=require&connect_timeout=30" | `""` |
| config.database.useAwsIamAuth | string | Set to true if you want to use AWS IAM authentication for the database. | `""` |
| config.database.username | string | The database username for Studio to connect with. This user should have appropriate permissions on the database. Can be specified as a plain string value or as a secret reference. Plain value example: username: "studio" Secret reference example: username:   secretName: "my-secret"   secretKey: "DB_USERNAME" | `""` |
| config.nodeSelector | object | Common pod scheduling configuration for all deployments. These settings can be overridden by component-specific configurations. Not possible to combine with component-specific configurations for each scheduling option. | `{}` |
| config.tolerations | list | Pod tolerations for all deployments. These settings can be overridden by component-specific configurations. | `[]` |
| deploymentAnnotations | object | Annotations to add to all Studio resources. These annotations are applied globally to all resources (Deployments, Services, Ingresses, Jobs, HPAs, ConfigMaps, ServiceAccounts). On key conflicts these win over app.annotations and eventIngestion.annotations. Example:   key: "value" Ref: https://kubernetes.io/docs/concepts/overview/working-with-objects/annotations/ | `{}` |
| deploymentLabels | object | Labels to add to all Studio deployment. | `{}` |
| dnsConfig | object | Pod's DNS config # ref: https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/#pod-dns-config | `{}` |
| dnsPolicy | string | Pod's DNS policy # ref: https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/#pod-s-dns-policy | `""` |
| eventIngestion.affinity | object | Affinity rules for the event ingestion pods. Applies only when eventIngestion.mode is separate. | `{}` |
| eventIngestion.annotations | object | Annotations to add to all Studio Event Ingestion resources. These annotations will be merged with deploymentAnnotations (deploymentAnnotations take precedence if keys conflict). Example:   custom.annotation/key: value Ref: https://kubernetes.io/docs/concepts/overview/working-with-objects/annotations/ | `{}` |
| eventIngestion.automountServiceAccountToken | bool | Whether the event ingestion pod is given a Kubernetes API token. Ingestion only talks to Kafka and PostgreSQL. Applies only when eventIngestion.mode is separate. | `false` |
| eventIngestion.autoscaling | object | Horizontal Pod Autoscaling configuration. Applies only when eventIngestion.mode is separate. | `{"enabled":false,"maxReplicas":100,"minReplicas":1,"targetCPUUtilizationPercentage":80}` |
| eventIngestion.autoscaling.enabled | bool | Whether to enable horizontal pod autoscaling. Applies only when eventIngestion.mode is separate. | `false` |
| eventIngestion.autoscaling.maxReplicas | int | Maximum number of replicas. Applies only when eventIngestion.mode is separate. | `100` |
| eventIngestion.autoscaling.minReplicas | int | Minimum number of replicas. Applies only when eventIngestion.mode is separate. | `1` |
| eventIngestion.autoscaling.targetCPUUtilizationPercentage | int | Target CPU utilization percentage. Applies only when eventIngestion.mode is separate. | `80` |
| eventIngestion.env | list | Extra environment variables for the event ingestion consumers, in native Kubernetes EnvVar format (name + value or valueFrom). Injected into the app container when mode is colocated, and into the sibling ingestion Deployment when mode is separate. The chart sets no Kafka variables itself: in colocated or separate mode, configure the Kafka connection here (secrets via valueFrom or envFrom). See the README section "Event Ingestion and Kafka" for the variables. Example:   - name: KAFKA_BROKER_ADDRESS     value: "kafka.example.com:9092" | `[]` |
| eventIngestion.envFrom | list | Additional environment variables from ConfigMap or Secret. Example: - configMapRef:     name: my-configmap - secretRef:     name: my-secret | `[]` |
| eventIngestion.extraContainers | list | Additional containers to run alongside the main Event Ingestion container. Example: - name: sidecar   image: busybox   command: ["sh", "-c", "while true; do echo 'Sidecar running'; sleep 30; done"] | `[]` |
| eventIngestion.image | object | Container image settings for the event ingestion service. Applies only when eventIngestion.mode is separate. | `{"name":"studio","pullPolicy":"IfNotPresent"}` |
| eventIngestion.image.name | string | Unified studio image for the separate ingestion Deployment. Applies only when eventIngestion.mode is separate. | `"studio"` |
| eventIngestion.image.pullPolicy | string | Container image pull policy. Applies only when eventIngestion.mode is separate. | `"IfNotPresent"` |
| eventIngestion.mode | string | Event-ingestion topology. disabled (default): no Kafka consumer and no KAFKA_* env. Mantle agents send events to /api/events over HTTP. colocated: ENABLE_EVENT_INGESTION=true on the app pod; no sibling Deployment. separate: deploy {release}-app-ingestion with STUDIO_ROLE=ingestion; app sets ENABLE_EVENT_INGESTION=false. Breaking: replaces eventIngestion.enabled. Do not set both semantics.  Applicability: - Both colocated and separate: Kafka-related keys under eventIngestion.env   (colocated injects them into the app Deployment; separate injects them into the ingestion Deployment). - Only mode: separate: replicaCount, image, resources, serviceAccount, autoscaling/HPA,   scheduling (nodeSelector / affinity / tolerations) for the sibling Deployment. - volumes / volumeMounts / envFrom / extraContainers: applied to the app pod when   colocated, and to the sibling Deployment when separate. | `"disabled"` |
| eventIngestion.nodeSelector | object | Which nodes the event ingestion pods can run on. Applies only when eventIngestion.mode is separate. | `{}` |
| eventIngestion.podAnnotations | object | Annotations to add to the event ingestion pod. Example:   container.apparmor.security.beta.kubernetes.io/studio-app-ingestion: runtime/default | `{}` |
| eventIngestion.podSecurityContext | object | Security settings for the entire pod. | `{"enabled":true}` |
| eventIngestion.podSecurityContext.enabled | bool | Whether to enable the pod security context. | `true` |
| eventIngestion.replicaCount | int | Number of replicas for the Event Ingestion deployment. Applies only when eventIngestion.mode is separate. | `1` |
| eventIngestion.resources | object | Resource limits and requests for the event ingestion service. Applies only when eventIngestion.mode is separate. | `{}` |
| eventIngestion.securityContext | object | Security settings for the event ingestion container. | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"enabled":true,"runAsNonRoot":true,"seccompProfile":{"type":"RuntimeDefault"}}` |
| eventIngestion.securityContext.allowPrivilegeEscalation | bool | Whether to allow privilege escalation. | `false` |
| eventIngestion.securityContext.capabilities | object | Linux capabilities configuration. | `{"drop":["ALL"]}` |
| eventIngestion.securityContext.capabilities.drop | list | Capabilities to drop from the container. | `["ALL"]` |
| eventIngestion.securityContext.enabled | bool | Whether to enable the security context. | `true` |
| eventIngestion.securityContext.runAsNonRoot | bool | Whether to run the container as a non-root user. | `true` |
| eventIngestion.securityContext.seccompProfile | object | Seccomp profile configuration. Kept active because the restricted Pod Security Standard requires a seccomp profile, and the pod-level one above is commented out. Ref: https://kubernetes.io/docs/tasks/configure-pod-container/security-context/#set-the-seccomp-profile-for-a-container | `{"type":"RuntimeDefault"}` |
| eventIngestion.securityContext.seccompProfile.type | string | Seccomp profile type. | `"RuntimeDefault"` |
| eventIngestion.serviceAccount | object | Kubernetes service account used by the event ingestion pod. Applies only when eventIngestion.mode is separate. | `{"annotations":{},"create":false,"name":""}` |
| eventIngestion.serviceAccount.annotations | object | Annotations to add to the service account. Applies only when eventIngestion.mode is separate. | `{}` |
| eventIngestion.serviceAccount.create | bool | Whether to create a new service account. Applies only when eventIngestion.mode is separate. | `false` |
| eventIngestion.serviceAccount.name | string | Name of the service account to use. Applies only when eventIngestion.mode is separate. | `""` |
| eventIngestion.tolerations | list | Tolerations for the event ingestion pods. Applies only when eventIngestion.mode is separate. | `[]` |
| eventIngestion.volumeMounts | list | Where to mount the volumes in the Event Ingestion container. Example: - name: config-volume   mountPath: /etc/config   readOnly: true | `[]` |
| eventIngestion.volumes | list | Additional volumes for the Event Ingestion container. Example: - name: config-volume   configMap:     name: special-config | `[]` |
| fullnameOverride | string | Override the full qualified app name. | `""` |
| global.extraDeploymentLabels | object | Map organizational structures onto system objects. https://kubernetes.io/docs/concepts/overview/working-with-objects/labels/ | `{}` |
| global.ingressAnnotations | object | Annotations added to the Studio app ingress and the Rasa Pro model-service ingress. Merged with per-ingress annotations (app.ingress.extraAnnotations, rasaPro.ingress.extraAnnotations), which win on key conflicts. Example:   cert-manager.io/cluster-issuer: letsencrypt-prod | `{}` |
| global.ingressClassName | string | Ingress class for the Studio app ingress and the Rasa Pro model-service ingress. Acts as a fallback: a per-ingress className (app.ingress.className, rasaPro.ingress.className) wins when set. | `""` |
| global.ingressHost | string | Single-host knob: set it once and the Studio app ingress and Rasa Pro model-service ingress and every derived URL (RASA_MODEL_SERVER_BASE_URL, WEB_CLIENT_URL, CORS) resolve from it. WARNING: when set it silently overrides per-component hosts, including rasaPro.ingress.hostName — leave it UNSET for split-host installs and use the per-ingress hosts (app.ingress.hostName, rasaPro.ingress.hostName) instead. | `nil` |
| hostNetwork | bool | Whether the pod may use the node network namespace. | `false` |
| imagePullSecrets | list | Repository pull secrets. | `[]` |
| nameOverride | string | Override name of app. | `""` |
| networkPolicy.allowIngressFrom | list | Peers allowed to reach the Studio app port. Required with denyAll; nodeCIDR only covers kubelet probes. | `[]` |
| networkPolicy.denyAll | bool | Whether to default-deny all ingress and egress before more specific rules apply. | `false` |
| networkPolicy.dnsNamespace | string | Namespace running cluster DNS, matched on kubernetes.io/metadata.name. | `"kube-system"` |
| networkPolicy.egressPorts | list | Destination ports Studio may reach. Defaults cover HTTP and HTTPS only — add your database, Kafka and object-storage ports. | `[{"port":443,"protocol":"TCP"},{"port":80,"protocol":"TCP"}]` |
| networkPolicy.enabled | bool | Whether to enable network policies. On its own this restricts egress of the Studio pods to the DNS namespace, `egressPorts` and the Studio/Rasa Pro pair. Ingress is not isolated unless `denyAll`, `nodeCIDR` or `allowIngressFrom` is set. `denyAll` adds a deny-all policy for both Ingress and Egress on the Studio pods. | `false` |
| networkPolicy.nodeCIDR | list | Node IP ranges allowed to reach pods. Required for kubelet probes when enabled. | `[]` |
| podLabels | object | Labels to add to all Studio pod(s) | `{}` |
| rasaPro.affinity | object | Affinity for the Rasa Pro pod. Empty falls back to `config.affinity`; set, it replaces it (no merge). | `{}` |
| rasaPro.automountServiceAccountToken | bool |  | `false` |
| rasaPro.enabled | bool | Deploy the Rasa Pro combined builder service. Set to `false` to use an external one and point `app.env` / `app.webClient.config` at it. | `true` |
| rasaPro.env | list | Extra environment variables, appended after the chart-owned `RASA_LICENSE` and `OPENAI_API_KEY`. Re-declaring either of those fails the render. | `[]` |
| rasaPro.envFrom | list | Extra `envFrom` sources. They cannot override the chart's `env` entries; use `rasaPro.env` for that. | `[]` |
| rasaPro.extraContainers | list | Sidecar containers, rendered verbatim after the `rasa-pro` container. | `[]` |
| rasaPro.extraVolumeMounts | list | Extra volumeMounts for the `rasa-pro` container, appended after the chart-owned ones. | `[]` |
| rasaPro.extraVolumes | list | Extra pod volumes, rendered verbatim after the chart-owned ones. | `[]` |
| rasaPro.image.pullPolicy | string |  | `"IfNotPresent"` |
| rasaPro.image.repository | string | Rasa Pro image repository. The image must contain `rasa.combined_builder_service`. | `"europe-west3-docker.pkg.dev/rasa-releases/rasa-pro/rasa-pro"` |
| rasaPro.image.tag | string | Rasa Pro image tag. | `"3.23.0-mantle-lite"` |
| rasaPro.ingress.className | string | Ingress class. Falls back to `global.ingressClassName`. | `""` |
| rasaPro.ingress.enabled | bool | Route `/modelservice` and `/builderservice` to Rasa Pro from outside the cluster. Off by default: Studio 2.0.0.dev14 and later reach Rasa Pro through the app's `/api/rasa` proxy and the in-cluster service. Turn it on only for direct access. From Rasa Pro 3.23.0rc1 the builder routes require a Studio-issued token; older images have no builder login check. | `false` |
| rasaPro.ingress.extraAnnotations | object | Annotations merged over `global.ingressAnnotations` (these win on conflict). | `{}` |
| rasaPro.ingress.hostName | string | Ingress host. `global.ingressHost` wins when set. The model-service and Copilot URLs are derived from the resolved host. Required while `rasaPro.ingress.enabled` is true: the render fails with no host. | `""` |
| rasaPro.ingress.labels | object |  | `{}` |
| rasaPro.ingress.tls | list |  | `[]` |
| rasaPro.initContainers | list | Init containers, rendered verbatim. Give each a restricted securityContext. | `[]` |
| rasaPro.license | object | Rasa Pro licence, exposed as `RASA_LICENSE`. | `{"secretKey":"RASA_PRO_LICENSE_SECRET_KEY","secretName":"studio-secrets"}` |
| rasaPro.livenessProbe.enabled | bool |  | `true` |
| rasaPro.livenessProbe.failureThreshold | int |  | `6` |
| rasaPro.livenessProbe.httpGet.path | string |  | `"/modelservice/health"` |
| rasaPro.livenessProbe.httpGet.port | int |  | `8000` |
| rasaPro.livenessProbe.httpGet.scheme | string |  | `"HTTP"` |
| rasaPro.livenessProbe.initialDelaySeconds | int |  | `0` |
| rasaPro.livenessProbe.periodSeconds | int |  | `15` |
| rasaPro.livenessProbe.successThreshold | int |  | `1` |
| rasaPro.livenessProbe.terminationGracePeriodSeconds | int |  | `30` |
| rasaPro.livenessProbe.timeoutSeconds | int |  | `5` |
| rasaPro.nodeSelector | object | Node selector for the Rasa Pro pod. Empty falls back to `config.nodeSelector`; set, it replaces it (no merge). | `{}` |
| rasaPro.openaiApiKey | object | OpenAI API key, exposed as `OPENAI_API_KEY`. | `{"secretKey":"OPENAI_API_KEY_SECRET_KEY","secretName":"studio-secrets"}` |
| rasaPro.persistence.create | bool | Mount a PersistentVolumeClaim at `/app/working-data`, where the combined builder service keeps trained models, agents and Copilot history. Off by default. Then `/app/working-data` is an `emptyDir`, which survives container restarts but is lost when the pod is replaced (every `helm upgrade` that changes the pod, rescheduling, node loss). Turn this on for a PVC, or send models to object storage with `RASA_REMOTE_STORAGE`. If you mount your own volume at `/app/working-data` via `extraVolumeMounts`, the chart adds no emptyDir. See "Model Storage" in the chart README. WARNING: production installs should set this to `true` together with `storageClassName`, or use `RASA_REMOTE_STORAGE`; the default loses models on pod replacement. See README "Model Storage" > "Option 1 — PersistentVolumeClaim" and MIGRATION.md step "2. Keep the Rasa Pro volume". | `false` |
| rasaPro.persistence.emptyDir.sizeLimit | string | Cap for the default `emptyDir` (e.g. `10Gi`), used when `create` is false. Empty means no cap: the volume can grow until the node runs low on disk and evicts pods. | `""` |
| rasaPro.persistence.storageClassName | string | Required once `create` is true; the render fails without it. The chart cannot guess it: the class is a property of your cluster (`kubectl get storageclass`). An unset value used to be replaced silently by the cluster default at admission, which Kubernetes then treats as an immutable field and refuses to reconcile on every later `helm upgrade`. Use "" to bind a classless PersistentVolume. | `nil` |
| rasaPro.persistence.storageRequests | string | Size requested by the PersistentVolumeClaim. Only read when `create` is true. | `"1Gi"` |
| rasaPro.podAnnotations | object |  | `{}` |
| rasaPro.podSecurityContext.enabled | bool |  | `true` |
| rasaPro.podSecurityContext.fsGroup | int | User ID of the container to access the mounted volume. | `1001` |
| rasaPro.readinessProbe.enabled | bool |  | `true` |
| rasaPro.readinessProbe.failureThreshold | int |  | `6` |
| rasaPro.readinessProbe.httpGet.path | string |  | `"/modelservice/health"` |
| rasaPro.readinessProbe.httpGet.port | int |  | `8000` |
| rasaPro.readinessProbe.httpGet.scheme | string |  | `"HTTP"` |
| rasaPro.readinessProbe.initialDelaySeconds | int |  | `0` |
| rasaPro.readinessProbe.periodSeconds | int |  | `15` |
| rasaPro.readinessProbe.successThreshold | int |  | `1` |
| rasaPro.readinessProbe.timeoutSeconds | int |  | `5` |
| rasaPro.replicaCount | int | Single replica only: `0` (paused) or `1`. Any other value fails the render. | `1` |
| rasaPro.resources | object | Resources limits and requests. Expect about 2 GB of memory at rest, before any training. | `{}` |
| rasaPro.securityContext.allowPrivilegeEscalation | bool |  | `false` |
| rasaPro.securityContext.capabilities.drop[0] | string |  | `"ALL"` |
| rasaPro.securityContext.enabled | bool |  | `true` |
| rasaPro.securityContext.runAsNonRoot | bool |  | `true` |
| rasaPro.securityContext.seccompProfile.type | string |  | `"RuntimeDefault"` |
| rasaPro.service.annotations | object |  | `{}` |
| rasaPro.service.port | int |  | `80` |
| rasaPro.serviceAccount.annotations | object |  | `{}` |
| rasaPro.serviceAccount.create | bool |  | `true` |
| rasaPro.serviceAccount.name | string | Name of the ServiceAccount. Defaults to the Rasa Pro fullname when `create` is true. | `""` |
| rasaPro.startupProbe | object | Gives the service up to periodSeconds * failureThreshold (300s) to start before liveness takes over, hence initialDelaySeconds 0 below. Keep it enabled, or raise the liveness `initialDelaySeconds`: liveness starts at 0 and would restart the pod before it has finished starting. | `{"enabled":true,"failureThreshold":30,"httpGet":{"path":"/modelservice/health","port":8000},"periodSeconds":10}` |
| rasaPro.terminationGracePeriodSeconds | int |  | `30` |
| rasaPro.tolerations | list | Tolerations for the Rasa Pro pod. Empty falls back to `config.tolerations`; set, it replaces it (no merge). | `[]` |
| repository | string | Image repository for Studio. | `"europe-west3-docker.pkg.dev/rasa-releases/studio/"` |
| tag | string | Image tag for all Studio images (unified studio image; Studio ≥ 2.0.0). Empty (default) uses `<appVersion>-latest`, for example `2.0.0-latest`. Rasa rebuilds that tag each day with the newest base image patches, so its content changes. To pin an exact image, set the plain version, for example `2.0.0`. It is used as written and gets no rebuilds. Only the default `repository` has the `-latest` tag. If you use another registry, such as Docker Hub or a mirror, copy the `-latest` tag there or set `tag`. | `""` |
