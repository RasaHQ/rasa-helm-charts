# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Overview

Helm charts for deploying Rasa products on Kubernetes (chart versions live in each `Chart.yaml`, not here — they drift):
- **`charts/studio/`** - Rasa Studio (chart 3.x): unified `app` Deployment (API + web client in one `studio` image, Better Auth at `/api/auth/*`), event ingestion via `eventIngestion.mode` (`colocated` | `separate` | `disabled`), and Rasa Pro (the combined builder service) rendered natively as `rasaPro` (`rasaPro.enabled`, default on). The old `rasa` subchart is gone; any top-level `rasa:` key fails the render.
- **`charts/rasa/`** - Rasa Pro: the Rasa Pro server. Deploys exactly one workload; action servers are bring-your-own.
- **`charts/op-kits/`** - Operator Kits: thin CRD-wrapper chart that creates custom resources for PostgreSQL (CloudNativePG), Kafka (Strimzi), and Valkey. The operators themselves must be **pre-installed** in the cluster — this chart only emits CRs (`postgresql.cnpg.io/v1`, `kafka.strimzi.io/v1`, `hyperspike.io/v1`), gated by `<component>.enabled` flags.

## Commands

Standard `helm` / `ct` / `pre-commit` invocations apply. Two non-obvious flags:
- `helm template` takes `--kube-version 1.37.0` — Helm 4.3's own default and the kind image we test against. CI passes no `--kube-version` at all. Neither chart reads `.Capabilities`, so the flag does not change rendered output; it only exercises the `kubeVersion` floor in `Chart.yaml`, which Helm checks against whatever value it resolves.
- No chart has dependencies today. If one is added, a **version bump** in `Chart.yaml` needs `helm dependency update`, not `build` — `build` only re-resolves what `Chart.lock` already pins.

## Before Every Commit

1. Increment `version` in `charts/<CHART>/Chart.yaml` (required by CI)
2. Run `helm lint --strict charts/<CHART>` (studio: add `-f charts/studio/ci/lint-values.yaml`, or lint fails on a missing `/config/database` host)
3. Run `pre-commit run --all-files`
4. Commit the auto-generated `README.md` alongside your changes

## Key Conventions

### YAML Formatting
Enforced mechanically by `lintconf.yaml` via `ct lint` — read that file rather than memorising the rules.

### Values Documentation
Use `# --` prefix for comments that should appear in the auto-generated README:
```yaml
# -- Enable or disable this component
enabled: false
```
Never manually edit `README.md` — always edit `README.md.gotmpl` and `values.yaml` comments instead.

### Values Schema (`values.schema.json`)
Both `charts/studio/` and `charts/rasa/` ship a `values.schema.json` that validates user-supplied values at `helm install`/`helm upgrade` time (op-kits has none). Key patterns validated:
- `config.connectionType`: enum `["http", "https"]`
- `imagePullPolicy`: enum `["Always", "IfNotPresent", "Never"]`
- Secret references: object with required `secretName` + `secretKey` (see `definitions.secretRef`) — includes Studio `app.authSecret`
- Dual-type fields (string or secret ref): use `definitions.secretRefOrString`
- Component toggles (`enabled`): boolean
- Studio `eventIngestion.mode`: `colocated` | `separate` | `disabled` (enforced in templates as well as schema)

Both schemas declare draft-07 and use the `definitions` keyword with `#/definitions/...` refs (NOT `$defs`, which is a draft-2019-09 keyword — Helm 4's stricter validator can silently skip `$defs` refs under a draft-07 declaration). Keep new `$ref`s pointing at `#/definitions/...`.

When adding new values to a chart that ships a schema, update `values.schema.json` accordingly. `helm lint --strict` validates the schema against default values, so defaults must satisfy the schema. The one exception is studio's required `config.database.host`, which `charts/studio/ci/lint-values.yaml` supplies.

### Chart Version Bumps
- Patch (`1.3.2` → `1.3.3`): bug fixes
- Minor (`1.3.2` → `1.4.0`): new features
- Major (`1.3.2` → `2.0.0`): breaking changes

### Release Branch Versioning (`release/*`)
On `release/` branches, increment the version once and append `-rc.X`:
- Start: `2.0.2` → `2.0.3-rc.0`
- Each subsequent push: increment the rc counter (`-rc.1`, `-rc.2`, …)
- Before merging to `main`: remove the `-rc.X` suffix so the final version is `2.0.3`

CI blocks `-rc` suffixes on `main`. Release branches publish only `-rc` versions; the final version is published by the merge to `main`. A published version cannot be replaced with different content.

### Secret References Pattern
```yaml
password:
  secretName: "my-secrets"
  secretKey: "SECRET_KEY"
```

### Component Enablement
Most components use `<component>.enabled` flags. Studio specifics:
- `rasaPro.enabled` — the native Rasa Pro workload (`templates/studio/rasa-pro/`); single replica (`replicaCount` 0 or 1)
- `eventIngestion.mode` — `disabled` (default, no Kafka consumer), `colocated` (consumers on the app pod), or `separate` (sibling `{release}-app-ingestion` Deployment); Kafka installs must set `colocated` or `separate`. **`eventIngestion.enabled` was removed** — templates fail if it is set.

## Architecture Notes

- **Chart shapes differ.** No chart has dependencies. `studio` is the only one with a Helm hook Job. `rasa` is standalone. `op-kits` emits operator CRs only — no Deployments, Services, network policies, or `values.schema.json` — with templates grouped per operator (`cloudnativepg/`, `strimzi/`, `valkey/`).
- Each chart's `_helpers.tpl` defines naming helpers (`fullname`, `labels`, `selectorLabels`, `serviceAccountName`, `image`). Studio's is at `templates/_helpers.tpl`; rasa's is at `templates/helpers/_helpers.tpl`.
- Studio templates live under `templates/studio/{app,event-ingestion,rasa-pro}/`. There is **no** separate web-client Deployment — browser config is `app.webClient.config` → ConfigMap mounted at `/usr/src/app/webclient/config.js` on the app pod.
- Studio env helpers are in `templates/studio/_env.tpl`: `studio.envList` renders any user `EnvVar` list, and `studio.database.env` plus the `studio.app.*.env` templates render the chart-owned blocks. App auth uses `app.authSecret` → `AUTH_SECRET` / `BETTER_AUTH_BASE_URL` on the app Deployment.
- Top-level `repository` + `tag` feed the unified Studio image; `app.image.name` / `eventIngestion.image.name` default to `studio` (chart 3.0 requires Studio ≥ 2.0.0). Formerly `backend` / `studio-backend`.
- Rasa Pro's derived env (`RASA_MODEL_SERVER_BASE_URL`, `CORS_ORIGINS`, `STUDIO_AUTH_URL`, `STUDIO_TOKEN_ISSUER`) is `studio.rasaPro.derivedEnv` in `_helpers.tpl`; `rasaPro.env` may override those four, but not the chart-owned `RASA_LICENSE` / `OPENAI_API_KEY` / `STUDIO_EVENTS_CLIENT_SECRET` (`studio.rasaPro.ownedEnv`). Likewise `app.env` must not set `STUDIO_ENCRYPTION_KEY` / `STUDIO_EVENTS_CLIENT_SECRET` (`studio.app.validate`).
- Network policies follow a default-deny pattern: studio and rasa each include `deny-all.yaml`, `allow-dns-access.yaml`, `allow-egress.yaml`, `allow-ingress.yaml` and `ingress-egress-from-kubelet.yaml` (studio adds `allow-app-rasa-pro.yaml`). All hardcode `apiVersion: networking.k8s.io/v1`. **`op-kits` ships none** — the pre-installed operators own that surface.
- `README.md` files are auto-generated by helm-docs from `README.md.gotmpl` + `values.yaml` `# --` comments — never edit them by hand. Each chart also carries a root `_templates.gotmpl` that overrides helm-docs' `chart.valuesTable`, which is why the values table renders the way it does.
- Studio and rasa ship `values.schema.json` for input validation — `helm lint` enforces it automatically; update the schema when adding new values (include `app.authSecret` / `eventIngestion.mode` patterns as needed)
- Studio's database migration runs as a `pre-install,pre-upgrade` Helm hook Job with `hook-delete-policy: before-hook-creation,hook-succeeded` — failed jobs persist for debugging and are cleaned up automatically before the next upgrade

## Helm 4 Compatibility

Charts must lint and render cleanly under **both Helm 3 and Helm 4**. CI enforces this: `lint.yml` runs a `lint` job (Helm 3.22.0 via `ct lint`) and a parallel `lint-helm4` job (Helm 4.3.0 via `helm lint --strict`) on every PR. When writing or editing templates:

- **Never mutate `.Values`.** Helm 4 makes `.Values` read-only at render time, so `{{- $_ := set .Values.foo ... }}` breaks. Build a local dict (`merge`/`deepCopy`) instead.
- **Don't branch on `.Capabilities.KubeVersion` for API versions.** The floor is declared as `kubeVersion: ">=1.31.0-0"` in `charts/rasa/Chart.yaml` and `charts/studio/Chart.yaml` (`op-kits` declares none) and enforced by Helm, so templates never test it. In `rasa`, 1.31 is set by the PodDisruptionBudget's `unhealthyPodEvictionPolicy` (GA in 1.31); ingress hardcodes `networking.k8s.io/v1` with `pathType` and the `service:`/`port:` backend form, and the old `extensions/v1beta1` / `networking.k8s.io/v1beta1` fallbacks were removed. Raise `kubeVersion` if a template ever adopts a newer API.
- **Prefer `deepCopy` over `toYaml | fromYaml`** for deep-copying a values map before `merge`.
- **`helm registry login` takes a domain only in Helm 4** (no `https://` prefix). The OCI release action (`.github/actions/release-helm-charts-oci`) still passes a full URL and is pinned to Helm 3.22.0 — it must be updated before that action moves to Helm 4.

## CI / Release Pipeline

- **`lint.yml`** (on PR): `lint` (ct lint, Helm 3; on PRs into `main` that change a chart it also fails if a default Rasa image is not published, see `.github/scripts/check-images-exist.sh`), `lint-helm4` (helm lint --strict and the studio render tests, Helm 4), `render` (every case in `.github/scripts/render-all.sh`, on Helm 3 and Helm 4), `kube-linter` (over those rendered manifests) and `pod-security` (Kyverno, restricted Pod Security Standard). `render-all.sh` sets a minimum object count per case: **if a chart change removes objects, lower its floor in the same PR**. The values for the `full` cases are in `.github/ci-values/`. `ct.yaml` sets `check-version-increment: true`, so **every PR touching a chart must bump its `Chart.yaml` version** or CI fails. YAML lint rules live in `lintconf.yaml`.
- **`chart-version-bump.yaml`** (on push to `release/*`): fails when a chart changed without a new `version` since the previous push.
- **`check-rc.yaml`** (on PR): detects changed charts and uses `.github/actions/check-chart-rc` to gate on the `-rc` suffix. CI **blocks `-rc` versions from merging to `main`** (see Release Branch Versioning above).
- **Release**: per-product `*-release-candidate.yml` and `*-chart-release.yml` workflows package and push charts to an OCI registry (Google Artifact Registry) via `.github/actions/release-helm-charts-oci`, and `chart-release-github-pages.yml` maintains the Helm repo index on the `ci/helm-index` branch. Release tags are prefixed per chart (`studio-`, `rasa-`, `op-kits-`).
