{{/*
Expand the name of the chart.
*/}}
{{- define "rasa.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "rasa.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "rasa.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "rasa.labels" -}}
helm.sh/chart: {{ include "rasa.chart" . }}
{{ include "rasa.selectorLabels" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
{{- with .Values.global.extraDeploymentLabels }}
{{ toYaml . -}}
{{- end }}
{{- end }}

{{/*
Selector labels for Rasa OSS/Plus
*/}}
{{- define "rasa.selectorLabels" -}}
app.kubernetes.io/name: {{ include "rasa.name" . | quote }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Render topologySpreadConstraints, defaulting each entry's labelSelector to the
component's own selector labels. A constraint with no labelSelector matches no
pods, so the skew is always zero and the constraint would never bind.
Usage: include "rasa.topologySpreadConstraints" (dict "constraints" <list> "selectorLabels" (include "rasa.<component>.selectorLabels" $))
*/}}
{{- define "rasa.topologySpreadConstraints" -}}
{{- $selector := dict "matchLabels" (fromYaml .selectorLabels) -}}
{{- $out := list -}}
{{- range .constraints -}}
{{- $constraint := deepCopy . -}}
{{- if not (hasKey $constraint "labelSelector") -}}
{{- $_ := set $constraint "labelSelector" $selector -}}
{{- end -}}
{{- $out = append $out $constraint -}}
{{- end -}}
{{- toYaml $out -}}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "rasa.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "rasa.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Return DNS policy depends on host network configuration
*/}}
{{- define "rasa.dnsPolicy" -}}
{{- if and .Values.hostNetwork (empty .Values.dnsPolicy) }}
{{- print "ClusterFirstWithHostNet" }}
{{- else if and (not .Values.hostNetwork) (empty .Values.dnsPolicy) }}
{{- print "ClusterFirst" }}
{{- else if .Values.dnsPolicy }}
{{- .Values.dnsPolicy }}
{{- end }}
{{- end }}

{{/*
Determine rasa server to run with arguments
*/}}
{{- define "rasa.defaultArgs" -}}
- run
{{- if .Values.rasa.enableApi }}
- --enable-api
{{- end }}
- --port
- "{{ .Values.rasa.port }}"
{{- if .Values.rasa.cors }}
- --cors
- {{ .Values.rasa.cors | quote }}
{{- end }}
{{- if .Values.rasa.debugMode }}
- --debug
{{- end }}
{{- end -}}

{{/*
Report whether the chart itself starts the Rasa HTTP API.

The arguments the container gets decide it, mirroring deployment.yaml: with
args set, only args render; otherwise the chart builds them, with --enable-api
when rasa.enableApi is true, and appends extraArgs. An --enable-api entry in
whichever list renders counts. rasa.command is deliberately not part of this —
command and args render independently, so overriding the entrypoint leaves
--enable-api in place.
*/}}
{{- define "rasa.apiServed" -}}
{{- $served := false -}}
{{- $userArgs := .Values.extraArgs -}}
{{- if kindIs "invalid" .Values.args -}}
{{-   $served = .Values.rasa.enableApi -}}
{{- else -}}
{{-   $userArgs = .Values.args -}}
{{- end -}}
{{- range ($userArgs | default list) -}}
{{-   if contains "--enable-api" (toString .) -}}
{{-     $served = true -}}
{{-   end -}}
{{- end -}}
{{- if $served -}}
true
{{- end -}}
{{- end -}}

{{/*
Report whether an API credential reaches the container.

rasa.overrideEnv replaces the generated environment block, so it decides which
list to scan: a token in extraEnv is discarded as soon as overrideEnv is
non-empty, and an authToken or jwtSecret with it. Both this and deployment.yaml
test truthiness, so an empty overrideEnv keeps the generated block in both.
envFrom is opaque at render time, so it does not count: a credential imported
through envFrom must also be declared, as rasa.authToken / rasa.jwtSecret or an
AUTH_TOKEN / JWT_SECRET entry in extraEnv or overrideEnv.
*/}}
{{- define "rasa.apiAuthenticated" -}}
{{- $named := false -}}
{{- $env := .Values.overrideEnv | default (.Values.extraEnv | default list) -}}
{{- range $env -}}
{{-   if or (eq .name "AUTH_TOKEN") (eq .name "JWT_SECRET") -}}
{{-     $named = true -}}
{{-   end -}}
{{- end -}}
{{- if or $named (and (or .Values.rasa.authToken .Values.rasa.jwtSecret) (not .Values.overrideEnv)) -}}
true
{{- end -}}
{{- end -}}

{{/*
Report whether an enabled Rasa HTTP API authenticates nobody.

This alone only warrants a warning, not a refusal. enableApi has to default to
true because rasa run exits when it has neither a model nor the API to load one
through, so failing on this predicate would make a no-values install
unrenderable. allowUnauthenticatedApi silences both tiers for anyone who has
already decided an open API is acceptable.
*/}}
{{- define "rasa.apiUnauthenticated" -}}
{{- if and (include "rasa.apiServed" .) (not (include "rasa.apiAuthenticated" .)) (not .Values.rasa.allowUnauthenticatedApi) -}}
true
{{- end -}}
{{- end -}}

{{/*
Report whether this chart itself puts the Service on the network.

A ClusterIP Service is not a security boundary and a route to it can be added
without touching this chart, which is why the warning above is unconditional.
This predicate is narrower on purpose: it is what the chart can actually prove
it is doing, so it is what the chart is willing to refuse over. service.type is
defaulted rather than read directly, so `service: {}` does not read as routed.
*/}}
{{- define "rasa.apiRouted" -}}
{{- if or .Values.ingress.enabled (ne (.Values.service.type | default "ClusterIP") "ClusterIP") .Values.hostNetwork -}}
true
{{- end -}}
{{- end -}}

{{/*
Refuse to render an unauthenticated API that this chart routes traffic to.

Composed from the two predicates above rather than repeating their conditions,
so the NOTES warning and this refusal cannot drift apart: anything that fails
here also warns, and the warning is strictly the wider set.
*/}}
{{/*
Refuse an install that would run Rasa Pro without a licence.

overrideEnv replaces the generated environment, which is the only thing
carrying the licence, so adding one variable used to drop it silently.
Matches either env name rasa accepts: RASA_LICENSE, or the legacy
RASA_PRO_LICENSE. The Secret key behind it (rasa.license.secretKey) is
arbitrary and not inspected. extraEnv is additive, so it is not checked.
*/}}
{{- define "rasa.validateLicense" -}}
{{- if .Values.overrideEnv -}}
{{- $declared := false -}}
{{- range .Values.overrideEnv -}}
{{-   if or (eq .name "RASA_LICENSE") (eq .name "RASA_PRO_LICENSE") -}}
{{-     $declared = true -}}
{{-   end -}}
{{- end -}}
{{- if not $declared -}}
{{- fail "overrideEnv replaces the generated environment, so rasa.license is discarded and Rasa Pro starts unlicensed. Add a RASA_LICENSE entry to overrideEnv, or use extraEnv, which adds instead of replacing." -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "rasa.validateApiExposure" -}}
{{- if and (include "rasa.apiUnauthenticated" .) (include "rasa.apiRouted" .) -}}
{{- fail "This release routes traffic to an unauthenticated Rasa HTTP API, model-management endpoints included, because the container starts the API (rasa.enableApi, or --enable-api in args or extraArgs) and no credential reaches the container. Set rasa.authToken or rasa.jwtSecret (overrideEnv discards both, since it replaces the generated environment), or add AUTH_TOKEN / JWT_SECRET via overrideEnv or extraEnv (a credential imported through envFrom must be declared there too). Otherwise stop starting the API (rasa.enableApi=false, and no --enable-api in args or extraArgs), stop routing to it (ingress.enabled, a non-ClusterIP service.type, hostNetwork), or set rasa.allowUnauthenticatedApi=true if something in front already authenticates callers." -}}
{{- end -}}
{{- end -}}

{{/*
Merge a structured map with its raw-YAML counterpart, or return nothing when
both are empty.

configmap.yaml and both volume defines share this so they cannot disagree about
whether there is configuration to ship — they once did, and a raw value
produced a ConfigMap that nothing mounted. fromYaml reports a parse failure as a
map holding only an Error key, hence the length check.

Usage: include "rasa.mergedConfig" (dict "structured" ... "raw" ... "field" "integrationsRaw")
*/}}
{{- define "rasa.mergedConfig" -}}
{{- $merged := dict -}}
{{- if .raw -}}
{{-   $trimmed := .raw | toString | trim -}}
{{-   if $trimmed -}}
{{-     $parsed := fromYaml $trimmed -}}
{{-     if and (hasKey $parsed "Error") (eq (len $parsed) 1) -}}
{{-       fail (printf "rasa.%s is not valid YAML (reported while rendering the ConfigMap, which the Deployment checksums, so Helm may name deployment.yaml as the location): %s" .field (index $parsed "Error")) -}}
{{-     end -}}
{{-     $merged = $parsed -}}
{{-   end -}}
{{- end -}}
{{- if .structured -}}
{{-   $merged = mustMergeOverwrite $merged (deepCopy .structured) -}}
{{- end -}}
{{- if $merged -}}
{{- toYaml $merged -}}
{{- end -}}
{{- end -}}

{{/*
Report whether the chart has any integrations configuration to mount.
*/}}
{{- define "rasa.hasIntegrations" -}}
{{- include "rasa.mergedConfig" (dict "structured" .Values.rasa.integrations "raw" .Values.rasa.integrationsRaw "field" "integrationsRaw") -}}
{{- end -}}

{{/*
Refuse an enabled ingress with no routes.

An ingress with no rules routes nothing, and emitting `rules: null` is worse:
the API server accepts it and silently does nothing. Raw Kubernetes Ingress
keys get named because they are not chart values, so coalescing drops them and
the operator sees "hosts is empty" while looking at a block describing hosts.
*/}}
{{- define "rasa.validateIngressHosts" -}}
{{- if .Values.ingress.hosts -}}{{- else -}}
{{- $raw := list -}}
{{- range $k := (list "rules" "ingressClassName" "defaultBackend") -}}
{{- if hasKey $.Values.ingress $k -}}{{- $raw = append $raw (printf "ingress.%s" $k) -}}{{- end -}}
{{- end -}}
{{- $why := "" -}}
{{- if $raw -}}
{{- $why = printf " These keys are not chart values, so they were ignored: %s. Use ingress.className rather than ingressClassName; the chart builds the rest of the spec itself." (join ", " $raw) -}}
{{- end -}}
{{- fail (printf "ingress.enabled is true but ingress.hosts is empty, so the ingress would route nothing.%s\n\n  hosts:\n    - host: my.example.com\n      paths:                       # backend is this release's Service\n        - {path: /, pathType: Prefix}\n      extraPaths:                  # backend is whatever you name\n        - {path: /other, pathType: Prefix, serviceName: other-svc, servicePort: 8080}\n\nOr set ingress.enabled=false and route to the Service yourself." $why) -}}
{{- end -}}
{{- range .Values.ingress.hosts -}}
{{-   if not (or .paths .extraPaths) -}}
{{-     fail (printf "ingress.hosts entry %q has neither paths nor extraPaths, so its rule would route nothing and Kubernetes rejects it. Add at least one entry to paths (backend: this release's Service) or extraPaths." (toString .host)) -}}
{{-   end -}}
{{- end -}}
{{- end -}}

{{/*
Smallest number of replicas this release can run.

An HPA with minReplicas: 1 can sit at one replica, so autoscaling being on is
not on its own enough to make a disruption budget safe.
*/}}
{{- define "rasa.minReplicas" -}}
{{- if .Values.autoscaling.enabled -}}
{{- .Values.autoscaling.minReplicas | default 1 -}}
{{- else -}}
{{- .Values.replicaCount | default 1 -}}
{{- end -}}
{{- end -}}

{{/*
Refuse a PodDisruptionBudget that cannot do its job, or that would wedge the node.

minAvailable: 1 against a single-replica Deployment makes the node undrainable:
evicting the only pod violates the budget, so `kubectl drain` blocks forever and
cluster upgrades stall. A budget over one replica is also pointless. Failing is
better than skipping the object, because the operator asked for disruption
protection and would otherwise believe they had it.
*/}}
{{- define "rasa.validatePodDisruptionBudget" -}}
{{- if .Values.podDisruptionBudget.enabled -}}
{{- $min := include "rasa.minReplicas" . | int -}}
{{- if le $min 1 -}}
{{- fail (printf "podDisruptionBudget.enabled is true but this release runs at most one replica (effective minimum: %d). A budget over a single replica protects nothing and, with minAvailable, makes the node undrainable because evicting the only pod would violate it. Set replicaCount above 1, or autoscaling.minReplicas above 1, or podDisruptionBudget.enabled=false." $min) -}}
{{- end -}}
{{- $hasMin := not (kindIs "invalid" .Values.podDisruptionBudget.minAvailable) -}}
{{- $hasMax := not (kindIs "invalid" .Values.podDisruptionBudget.maxUnavailable) -}}
{{- if and $hasMin $hasMax -}}
{{- fail "podDisruptionBudget.minAvailable and podDisruptionBudget.maxUnavailable are mutually exclusive; Kubernetes rejects a PodDisruptionBudget that sets both. Both are unset in the chart defaults, so you have set both explicitly - drop one, or set it to null." -}}
{{- end -}}
{{- end -}}
{{- end -}}
