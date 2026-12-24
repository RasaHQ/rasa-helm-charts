{{/*
Expand the name of the chart.
*/}}
{{- define "studio.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "studio.fullname" -}}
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
{{- define "studio.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "studio.labels" -}}
helm.sh/chart: {{ include "studio.chart" . }}
{{ include "studio.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{ if .Values.global.extraDeploymentLabels -}}
{{- $.Values.global.extraDeploymentLabels | toYaml -}}
{{- end }}
{{- end }}

{{/*
Selector labels for Studio
*/}}
{{- define "studio.selectorLabels" -}}
app.kubernetes.io/name: {{ include "studio.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the app service account to use for Studio App
*/}}
{{- define "studio.app.serviceAccountName" -}}
{{- if .Values.app.serviceAccount.create }}
{{- default (printf "%s-app" (include "studio.fullname" .)) .Values.app.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.app.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Create the name of the eventIngestion service account to use for Event Ingestion
*/}}
{{- define "studio.eventIngestion.serviceAccountName" -}}
{{- if .Values.eventIngestion.serviceAccount.create }}
{{- default (printf "%s-app-ingestion" (include "studio.fullname" .)) .Values.eventIngestion.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.eventIngestion.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Create the name of the app migration service account to use for Database Migration Job
*/}}
{{- define "studio.app.migration.serviceAccountName" -}}
{{- if .Values.app.migration.serviceAccount.create }}
{{- default (printf "%s-app-migration" (include "studio.fullname" .)) .Values.app.migration.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.app.migration.serviceAccount.name }}
{{- end }}
{{- end }}


{{/*
Return DNS policy depends on host network configuration
*/}}
{{- define "studio.dnsPolicy" -}}
{{- if and .Values.hostNetwork (empty .Values.dnsPolicy) }}
{{- print "ClusterFirstWithHostNet" }}
{{- else if and (not .Values.hostNetwork) (empty .Values.dnsPolicy) }}
{{- print "ClusterFirst" }}
{{- else if .Values.dnsPolicy }}
{{- .Values.dnsPolicy }}
{{- end }}
{{- end }}

{{/*
Return annotations for deployment, combining global and per-deployment annotations for Studio App
*/}}
{{- define "app.deployment.annotations" -}}
{{- $global := .Values.deploymentAnnotations | default dict | deepCopy }}
{{- $additional := .Values.app.annotations | default dict | deepCopy }}
{{- $annotations := mergeOverwrite $additional $global -}}
{{- if $annotations -}}
annotations:
  {{- toYaml $annotations | nindent 2 }}
{{- end -}}
{{- end }}

{{/*
Return annotations for deployment, combining global and per-deployment annotations for Event Ingestion
*/}}
{{- define "eventingestion.deployment.annotations" -}}
{{- $global := .Values.deploymentAnnotations | default dict | deepCopy }}
{{- $additional := .Values.eventIngestion.annotations | default dict }}
{{- $annotations := merge $global $additional -}}
{{- if $annotations -}}
annotations:
  {{- toYaml $annotations | nindent 2 }}
{{- end -}}
{{- end }}


{{/*
Return annotations for ingress, combining global and per-service annotations for Studio App
*/}}
{{- define "app.ingress.annotations" -}}
{{- $global := dig "ingressAnnotations" (dict) (.Values.global | default dict) | default dict | deepCopy }}
{{- $additional := .Values.app.ingress.extraAnnotations | default dict | deepCopy }}
{{- /* Component wins on key conflicts: global.ingressAnnotations is a baseline
       applied to every ingress, per-ingress annotations are local exceptions. */ -}}
{{- $annotations := mergeOverwrite $global $additional -}}
{{- if $annotations -}}
annotations:
  {{- toYaml $annotations | nindent 2 }}
{{- end -}}
{{- end }}


{{/*
Image tag for all Studio images. An explicit `tag` is used exactly as set. The
default is `<appVersion>-latest`, the tag that gets the daily security rebuilds.
The plain `<appVersion>` tag is never rebuilt.
*/}}
{{- define "studio.imageTag" -}}
{{- .Values.tag | default (printf "%s-latest" .Chart.AppVersion) -}}
{{- end -}}

{{/*
Return image repository with tag and image name for Studio App
*/}}
{{- define "studio.app.image" -}}
{{- if hasSuffix "/" .Values.repository -}}
"{{ .Values.repository }}{{ .Values.app.image.name }}:{{ include "studio.imageTag" . }}"
{{- else -}}
"{{ .Values.repository }}/{{ .Values.app.image.name }}:{{ include "studio.imageTag" . }}"
{{- end -}}
{{- end -}}

{{/*
Return image repository with tag and image name for Studio App migration
*/}}
{{- define "studio.migration.image" -}}
{{- if hasSuffix "/" .Values.repository -}}
"{{ .Values.repository }}{{ .Values.app.migration.image.name }}:{{ include "studio.imageTag" . }}"
{{- else -}}
"{{ .Values.repository }}/{{ .Values.app.migration.image.name }}:{{ include "studio.imageTag" . }}"
{{- end -}}
{{- end -}}

{{/*
Return image repository with tag and image name for Event Ingestion
*/}}
{{- define "studio.eventIngestion.image" -}}
{{- if hasSuffix "/" .Values.repository -}}
"{{ .Values.repository }}{{ .Values.eventIngestion.image.name }}:{{ include "studio.imageTag" . }}"
{{- else -}}
"{{ .Values.repository }}/{{ .Values.eventIngestion.image.name }}:{{ include "studio.imageTag" . }}"
{{- end -}}
{{- end -}}


{{/*
Studio App pod scheduling configuration: each app.* key wins, else the
config.* default. Whole-key replacement, never merged.
*/}}
{{- define "studio.app.scheduling" -}}
{{- with (.Values.app.nodeSelector | default .Values.config.nodeSelector) }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (.Values.app.affinity | default .Values.config.affinity) }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (.Values.app.tolerations | default .Values.config.tolerations) }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Event Ingestion pod scheduling configuration: each eventIngestion.* key wins,
else the config.* default. Whole-key replacement, never merged.
*/}}
{{- define "studio.eventIngestion.scheduling" -}}
{{- with (.Values.eventIngestion.nodeSelector | default .Values.config.nodeSelector) }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (.Values.eventIngestion.affinity | default .Values.config.affinity) }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (.Values.eventIngestion.tolerations | default .Values.config.tolerations) }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}


{{/*
Rasa Pro pod scheduling configuration: each rasaPro.* key wins, else the
config.* default. Whole-key replacement, never merged.
*/}}
{{- define "studio.rasaPro.scheduling" -}}
{{- with (.Values.rasaPro.nodeSelector | default .Values.config.nodeSelector) }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (.Values.rasaPro.affinity | default .Values.config.affinity) }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (.Values.rasaPro.tolerations | default .Values.config.tolerations) }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Studio App migration pod scheduling configuration: each app.migration.* key
wins, else the config.* default. Whole-key replacement, never merged.
*/}}
{{- define "studio.app.migration.scheduling" -}}
{{- with (.Values.app.migration.nodeSelector | default .Values.config.nodeSelector) }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (.Values.app.migration.affinity | default .Values.config.affinity) }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (.Values.app.migration.tolerations | default .Values.config.tolerations) }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Rasa Pro fullname: <studio.fullname>-rasa-pro
*/}}
{{- define "studio.rasaPro.fullname" -}}
{{- printf "%s-rasa-pro" (include "studio.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Selector labels for Rasa Pro
*/}}
{{- define "studio.rasaPro.selectorLabels" -}}
{{ include "studio.selectorLabels" . }}
app.kubernetes.io/component: rasa-pro
{{- end -}}

{{/*
Name of the Rasa Pro service account
*/}}
{{- define "studio.rasaPro.serviceAccountName" -}}
{{- if .Values.rasaPro.serviceAccount.name -}}
{{- .Values.rasaPro.serviceAccount.name -}}
{{- else if .Values.rasaPro.serviceAccount.create -}}
{{- include "studio.rasaPro.fullname" . -}}
{{- else -}}
default
{{- end -}}
{{- end -}}

{{/*
Name of the Rasa Pro model-data PersistentVolumeClaim.
Keep this name: a new one creates an empty claim and leaves the stored models behind.
*/}}
{{- define "studio.rasaPro.pvcName" -}}
{{- printf "rasa-pro-data-pvc-%s" .Release.Namespace -}}
{{- end -}}

{{/*
Resolve the Rasa Pro ingress host. Same precedence as the Studio App:
global.ingressHost, else rasaPro.ingress.hostName, else empty.
*/}}
{{- define "studio.rasaPro.host" -}}
{{- $globalHost := dig "ingressHost" "" (.Values.global | default dict) -}}
{{- if $globalHost -}}
{{- $globalHost -}}
{{- else if .Values.rasaPro.ingress.hostName -}}
{{- .Values.rasaPro.ingress.hostName -}}
{{- end -}}
{{- end -}}

{{/*
Rasa Pro public base URL (scheme + host). Callers append /modelservice or
/builderservice, both fixed by the ingress.
*/}}
{{- define "studio.rasaPro.publicUrl" -}}
{{- printf "%s://%s" .Values.config.connectionType (include "studio.rasaPro.host" .) -}}
{{- end -}}

{{/*
Annotations for the Rasa Pro ingress. The component wins over
global.ingressAnnotations on key conflicts, as for the Studio App.
*/}}
{{- define "studio.rasaPro.ingress.annotations" -}}
{{- $global := dig "ingressAnnotations" (dict) (.Values.global | default dict) | default dict | deepCopy }}
{{- $additional := .Values.rasaPro.ingress.extraAnnotations | default dict | deepCopy }}
{{- $annotations := mergeOverwrite $global $additional -}}
{{- if $annotations -}}
annotations:
  {{- toYaml $annotations | nindent 2 }}
{{- end -}}
{{- end }}

{{/*
Chart-owned Rasa Pro variables and the value that sets each. The single list
behind both studio.rasaPro.env and studio.rasaPro.validate.
*/}}
{{- define "studio.rasaPro.ownedEnv" -}}
{{- toYaml (list
  (dict "name" "RASA_LICENSE" "path" "rasaPro.license" "value" .Values.rasaPro.license)
  (dict "name" "OPENAI_API_KEY" "path" "rasaPro.openaiApiKey" "value" .Values.rasaPro.openaiApiKey)
  (dict "name" "STUDIO_EVENTS_CLIENT_SECRET" "path" "app.previewEventsSecret" "value" .Values.app.previewEventsSecret)) -}}
{{- end -}}

{{/*
Derived Rasa Pro variables. Unlike the owned ones, rasaPro.env may override
each: a user entry with the same name replaces the chart's.
*/}}
{{- define "studio.rasaPro.derivedEnv" -}}
- name: RASA_MODEL_SERVER_BASE_URL
  value: {{ printf "%s/modelservice" (include "studio.rasaPro.publicUrl" .) | quote }}
- name: CORS_ORIGINS
  value: {{ include "studio.webClientUrl" . | quote }}
- name: STUDIO_AUTH_URL
  value: {{ printf "http://%s-app:%v" (include "studio.fullname" .) .Values.app.service.port | quote }}
- name: STUDIO_TOKEN_ISSUER
  value: {{ printf "%s/api/auth" (include "studio.webClientUrl" .) | quote }}
{{- end -}}

{{/*
Chart-owned Rasa Pro environment, then derived variables rasaPro.env does not
override, then rasaPro.env.
*/}}
{{- define "studio.rasaPro.env" -}}
{{- range (include "studio.rasaPro.ownedEnv" . | fromYamlArray) }}
- name: {{ .name }}
  valueFrom:
    secretKeyRef:
      name: {{ .value.secretName | quote }}
      key: {{ .value.secretKey | quote }}
{{- end }}
{{- $userNames := list }}
{{- range (.Values.rasaPro.env | default list) }}
{{- $userNames = append $userNames .name }}
{{- end }}
{{- range (include "studio.rasaPro.derivedEnv" . | fromYamlArray) }}
{{- if not (has .name $userNames) }}
- name: {{ .name }}
  value: {{ .value | quote }}
{{- end }}
{{- end }}
{{- with .Values.rasaPro.env }}
{{ include "studio.envList" . }}
{{- end }}
{{- end -}}

{{/*
Validate rasaPro values. Every template that reads .Values.rasaPro includes
this first, so a stale `rasa:` key or a missing `rasaPro` map fails with a
readable message whichever template renders first. The replica and env checks
only apply when rasaPro.enabled: the combined service is single-replica, and
rasaPro.env must not re-declare a chart-owned variable (duplicate names break
server-side apply and are ambiguous).
*/}}
{{- define "studio.rasaPro.validate" -}}
{{- if hasKey .Values "rasa" -}}
{{- fail "`rasa:` was replaced by `rasaPro:` in chart 3.0.0. Rasa Pro is now part of this chart, not a subchart. Move your settings using the key table in MIGRATION.md, \"Rasa Pro is part of this chart\"." -}}
{{- end -}}
{{- /* Helm drops a null key when coalescing, so `rasaPro: null` arrives as a missing key. */ -}}
{{- if not (kindIs "map" .Values.rasaPro) -}}
{{- fail "rasaPro must be a map. It is missing or null: do not set `rasaPro: null`, use `rasaPro.enabled: false` to turn Rasa Pro off" -}}
{{- end -}}
{{- if .Values.rasaPro.enabled -}}
{{- $replicas := .Values.rasaPro.replicaCount -}}
{{- if not (has (int $replicas) (list 0 1)) -}}
{{- fail (printf "rasaPro.replicaCount is %v, must be 0 or 1. The combined builder service is single-replica (Recreate strategy, ReadWriteOnce volume)" $replicas) -}}
{{- end -}}
{{- $owned := include "studio.rasaPro.ownedEnv" . | fromYamlArray -}}
{{- range (.Values.rasaPro.env | default list) -}}
{{- $name := .name -}}
{{- range $owned -}}
{{- if eq .name $name -}}
{{- fail (printf "rasaPro.env declares %s, which the chart sets itself. Set it with %s instead" $name .path) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Fail when a user env list re-declares a variable the chart already emits for
that workload: a duplicate name breaks server-side apply and is ambiguous.
Context is a dict: env (the user list), owned (name -> hint), path (values path).
*/}}
{{- define "studio.env.checkOwned" -}}
{{- range (.env | default list) -}}
{{- $name := toString .name -}}
{{- if hasKey $.owned $name -}}
{{- fail (printf "%s declares %s, which the chart sets itself. %s" $.path $name (get $.owned $name)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
User env lists must not re-declare chart-owned variables of their workload.
The owned names mirror what the templates emit: the database block, the fixed
secrets and URLs, and the conditional blocks only when they render. Variables
the chart lets users override (RASA_PRO_URL, the telemetry switches) are owned
only for eventIngestion.env in colocated mode, which has no override path.
*/}}
{{- define "studio.app.validate" -}}
{{- $fixed := "The chart fixes its value, so remove it" -}}
{{- $db := dict -}}
{{- range (include "studio.database.env" . | fromYamlArray) -}}
{{- $_ := set $db .name "Set it with config.database instead" -}}
{{- end -}}
{{- $role := dict "STUDIO_ROLE" $fixed -}}
{{- $app := mergeOverwrite (deepCopy $db) $role (dict
  "WEB_CLIENT_URL" $fixed
  "BETTER_AUTH_BASE_URL" $fixed
  "ENABLE_EVENT_INGESTION" $fixed
  "AUTH_SECRET" "Set it with app.authSecret instead"
  "STUDIO_ENCRYPTION_KEY" "Set it with app.encryptionKey instead"
  "STUDIO_EVENTS_CLIENT_SECRET" "Set it with app.previewEventsSecret instead") -}}
{{- if .Values.app.initialAdmin.email -}}
{{- $_ := set $app "INITIAL_ADMIN_EMAIL" "Set it with app.initialAdmin.email instead" -}}
{{- $_ := set $app "INITIAL_ADMIN_PASSWORD" "Set it with app.initialAdmin.password instead" -}}
{{- end -}}
{{- if .Values.app.github -}}
{{- range (list "GITHUB_APP_ID" "GITHUB_APP_INSTALLATION_ID" "GITHUB_APP_PRIVATE_KEY") -}}
{{- $_ := set $app . "Set it with app.github instead" -}}
{{- end -}}
{{- end -}}
{{- $mode := include "studio.eventIngestion.mode" . -}}
{{- include "studio.env.checkOwned" (dict "env" .Values.app.env "owned" $app "path" "app.env") -}}
{{- if eq $mode "colocated" -}}
{{- $names := list -}}
{{- range (.Values.app.env | default list) -}}
{{- $names = append $names (toString .name) -}}
{{- end -}}
{{- range (.Values.eventIngestion.env | default list) -}}
{{- if has (toString .name) $names -}}
{{- fail (printf "%s is declared in both app.env and eventIngestion.env. In colocated mode both lists go to the same container, so declare it in one of them" (toString .name)) -}}
{{- end -}}
{{- end -}}
{{- $colo := deepCopy $app -}}
{{- if and .Values.rasaPro.enabled (not (has "RASA_PRO_URL" $names)) -}}
{{- $_ := set $colo "RASA_PRO_URL" "Set it in app.env instead" -}}
{{- end -}}
{{- range (list "STUDIO_TELEMETRY_ENABLED" "STUDIO_USER_ID_TELEMETRY_ENABLED") -}}
{{- if not (has . $names) -}}
{{- $_ := set $colo . "Set it with app.telemetry, or in app.env, instead" -}}
{{- end -}}
{{- end -}}
{{- include "studio.env.checkOwned" (dict "env" .Values.eventIngestion.env "owned" $colo "path" "eventIngestion.env") -}}
{{- end -}}
{{- if eq $mode "separate" -}}
{{- $sep := mergeOverwrite (deepCopy $db) $role -}}
{{- include "studio.env.checkOwned" (dict "env" .Values.eventIngestion.env "owned" $sep "path" "eventIngestion.env") -}}
{{- end -}}
{{- if .Values.app.migration.enabled -}}
{{- include "studio.env.checkOwned" (dict "env" .Values.app.migration.env "owned" (mergeOverwrite (deepCopy $db) $role) "path" "app.migration.env") -}}
{{- end -}}
{{- end -}}

{{/*
Validate values the chart cannot install without.

Only covers what is visible at render time. Secret *contents* are not — a short
AUTH_SECRET or an expired licence cannot be seen here, and a missing Secret key
already blocks container start. What is checked is config that can produce a
fully successful install with a broken release.
*/}}
{{- define "studio.requiredValues.validate" -}}
{{- $db := .Values.config.database -}}
{{- if hasKey $db "backendDatabaseName" -}}
{{- fail "config.database.backendDatabaseName was renamed to config.database.databaseName in chart 3.0.0. Move its value (string or Secret reference) there unchanged, so the migration Job and the app keep the same database" -}}
{{- end -}}
{{- if and (ne ($db.useAwsIamAuth | toString) "true") (not $db.password) -}}
{{- fail "config.database.password is required unless config.database.useAwsIamAuth is \"true\" — set config.database.password.secretName and .secretKey, or enable IAM auth" -}}
{{- end -}}
{{- end -}}

{{/*
Validate event-ingestion topology configuration.
*/}}
{{- define "studio.eventIngestion.validate" -}}
{{- if hasKey .Values.eventIngestion "enabled" -}}
{{- fail "eventIngestion.enabled was removed; use eventIngestion.mode: colocated|separate|disabled" -}}
{{- end -}}
{{- $mode := .Values.eventIngestion.mode | default "disabled" -}}
{{- if not (has $mode (list "colocated" "separate" "disabled")) -}}
{{- fail (printf "eventIngestion.mode must be one of colocated|separate|disabled, got %q" $mode) -}}
{{- end -}}
{{- $colocated := eq $mode "colocated" -}}
{{- $separate := eq $mode "separate" -}}
{{- if and $colocated $separate -}}
{{- fail "invalid eventIngestion.mode: colocated and separate cannot both be active" -}}
{{- end -}}
{{- end -}}

{{/*
Return the event-ingestion mode.
*/}}
{{- define "studio.eventIngestion.mode" -}}
{{- .Values.eventIngestion.mode | default "disabled" -}}
{{- end -}}

{{/*
Report whether event ingestion is co-located with the Studio App.

Each emits "true" or nothing, never the string "false". include returns a
string and Go templates treat any non-empty string as true, so a helper
returning "false" would make `{{ if include ... }}` fire in every mode. This
shape matches the rest of both charts and lets the guard be written plainly.

The chart's own event-ingestion templates inline
`eq (include "studio.eventIngestion.mode" .) "separate"`, so these three are
intentionally unreferenced here -- they exist so anyone extending the chart
can branch on the mode without repeating the comparison.
*/}}
{{- define "studio.eventIngestion.isColocated" -}}
{{- if eq (include "studio.eventIngestion.mode" .) "colocated" -}}
true
{{- end -}}
{{- end -}}

{{/*
Report whether event ingestion runs in a separate deployment.
*/}}
{{- define "studio.eventIngestion.isSeparate" -}}
{{- if eq (include "studio.eventIngestion.mode" .) "separate" -}}
true
{{- end -}}
{{- end -}}

{{/*
Report whether event ingestion is disabled.
*/}}
{{- define "studio.eventIngestion.isDisabled" -}}
{{- if eq (include "studio.eventIngestion.mode" .) "disabled" -}}
true
{{- end -}}
{{- end -}}

{{/*
Resolve the Studio App ingress host.
*/}}
{{- define "studio.appHost" -}}
{{- $globalHost := dig "ingressHost" "" (.Values.global | default dict) -}}
{{- if $globalHost -}}
{{- /* global.ingressHost means "one host for everything", so it wins: the
       derived URLs must match the host actually served. */ -}}
{{- $globalHost -}}
{{- else if .Values.app.ingress.hostName -}}
{{- .Values.app.ingress.hostName -}}
{{- end -}}
{{- end -}}


{{/*
Studio App external URL: the base of WEB_CLIENT_URL,
BETTER_AUTH_BASE_URL, STUDIO_TOKEN_ISSUER and CORS_ORIGINS. Each of them
breaks with an empty host, so the render fails instead.
*/}}
{{- define "studio.webClientUrl" -}}
{{- $host := include "studio.appHost" . -}}
{{- if not $host -}}
{{- fail "Set global.ingressHost or app.ingress.hostName to the host that browsers use for Studio. Better Auth, the Rasa Pro token issuer and the web client URLs are built from it" -}}
{{- end -}}
{{- printf "%s://%s" .Values.config.connectionType $host -}}
{{- end -}}
