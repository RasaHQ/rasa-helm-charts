{{/*
Render a native EnvVar list, stringifying scalar values.
Values often arrive as YAML/JSON booleans or numbers (Pulumi YAML coerces
"true"/"false" config strings to booleans; `--set x=true` does the same),
but Kubernetes requires EnvVar.value to be a string — so scalars are
stringified and quoted here. valueFrom entries pass through verbatim.
*/}}
{{- define "studio.envList" -}}
{{- range . }}
- name: {{ .name }}
  {{- if hasKey . "value" }}
  value: {{ .value | toString | quote }}
  {{- end }}
  {{- with .valueFrom }}
  valueFrom:
    {{- toYaml . | nindent 4 }}
  {{- end }}
{{- end }}
{{- end -}}





{{/*
Database Environment Variables

Included by all three database clients: the app Deployment, the standalone
event-ingestion Deployment, and the migration Job. Event ingestion is a
first-class client with its own connection pool, not a borrower of the app's
— which is why config.database lives under config: rather than app:.
Keep app-only env in studio.app.*.env helpers instead.
*/}}
{{- define "studio.database.env" -}}
{{- with .Values.config.database }}
- name: DB_USER
  {{- if kindIs "map" .username }}
  valueFrom:
    secretKeyRef:
      name: {{ .username.secretName | quote }}
      key: {{ .username.secretKey | quote }}
  {{- else }}
  value: {{ .username | quote }}
  {{- end }}
{{- if ne (.useAwsIamAuth | toString) "true" }}
- name: DB_PASS
  valueFrom:
    secretKeyRef:
      name: {{ .password.secretName | quote }}
      key: {{ .password.secretKey | quote }}
{{- end }}
- name: DB_HOST
  {{- if kindIs "map" .host }}
  valueFrom:
    secretKeyRef:
      name: {{ .host.secretName | quote }}
      key: {{ .host.secretKey | quote }}
  {{- else }}
  value: {{ .host | quote }}
  {{- end }}
- name: DB_PORT
  value: {{ .port | quote }}
- name: DB_NAME
  {{- if kindIs "map" .databaseName }}
  valueFrom:
    secretKeyRef:
      name: {{ .databaseName.secretName | quote }}
      key: {{ .databaseName.secretKey | quote }}
  {{- else }}
  value: {{ .databaseName | quote }}
  {{- end }}
- name: DB_QUERY
  value: {{ .queryParams | quote }}
{{- if and (not (empty .awsRegion)) (eq (.useAwsIamAuth | toString) "true") }}
- name: AWS_REGION
  value: {{ .awsRegion | quote }}
{{- end }}
{{- if and (not (empty .iamDbUsername)) (eq (.useAwsIamAuth | toString) "true") }}
- name: IAM_DB_USER
  value: {{ .iamDbUsername | quote }}
{{- end }}
{{- if eq (.useAwsIamAuth | toString) "true" }}
- name: USE_AWS_IAM_AUTH
  value: "true"
{{- end }}
{{- end }}
{{- end -}}


{{/*
Studio App Initial Admin Environment Variables

Rendered only when `app.initialAdmin.email` is non-empty, so an install that
already has an admin never needs the password Secret key to exist.
App-only: the backend creates the account on startup.
Context is the `app.initialAdmin` map, not the root.
*/}}
{{- define "studio.app.initialAdmin.env" -}}
- name: INITIAL_ADMIN_EMAIL
  value: {{ .email | quote }}
- name: INITIAL_ADMIN_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ .password.secretName | quote }}
      key: {{ .password.secretKey | quote }}
{{- end -}}


{{/*
Studio App GitHub App Environment Variables

Caller guards on a non-empty `app.github`; the schema enforces all-or-none, so
every key is present here.
App-only: the migration Job and event-ingestion deployment never read these.
Context is the `app.github` map, not the root.
*/}}
{{- define "studio.app.github.env" -}}
- name: GITHUB_APP_ID
  valueFrom:
    secretKeyRef:
      name: {{ .appId.secretName | quote }}
      key: {{ .appId.secretKey | quote }}
- name: GITHUB_APP_INSTALLATION_ID
  valueFrom:
    secretKeyRef:
      name: {{ .installationId.secretName | quote }}
      key: {{ .installationId.secretKey | quote }}
- name: GITHUB_APP_PRIVATE_KEY
  valueFrom:
    secretKeyRef:
      name: {{ .privateKey.secretName | quote }}
      key: {{ .privateKey.secretKey | quote }}
{{- end -}}


{{/*
Studio App AI Tagging Environment Variables

FEATURE_FLAG_AI_TAGGING is rendered so the flag is explicit in the pod spec.
AI_TAGGING_PRO_URL is rendered only when `proUrl` is non-empty. A variable
whose name is also set in `app.env` is skipped here, so the pod never gets a
duplicate name and the `app.env` entry wins.
App-only: the backend reads these; the browser flag comes from the configmap.
Context is a dict: `aiTagging` is the `app.aiTagging` map, `env` is the
`app.env` list.
*/}}
{{- define "studio.app.aiTagging.env" -}}
{{- $names := list }}
{{- range .env }}
{{- $names = append $names .name }}
{{- end }}
{{- if not (has "FEATURE_FLAG_AI_TAGGING" $names) }}
- name: FEATURE_FLAG_AI_TAGGING
  value: {{ .aiTagging.enabled | toString | quote }}
{{- end }}
{{- if and .aiTagging.proUrl (not (has "AI_TAGGING_PRO_URL" $names)) }}
- name: AI_TAGGING_PRO_URL
  value: {{ .aiTagging.proUrl | quote }}
{{- end }}
{{- end -}}


{{/*
RASA_PRO_URL of the bundled Rasa Pro on the Studio App. Skipped when app.env
declares RASA_PRO_URL, or MS_API_URL or COPILOT_API_URL, which Studio still
reads when RASA_PRO_URL is unset.
Context is the root.
*/}}
{{- define "studio.app.rasaPro.env" -}}
{{- if .Values.rasaPro.enabled }}
{{- $declared := false }}
{{- range (.Values.app.env | default list) }}
{{- if has .name (list "RASA_PRO_URL" "MS_API_URL" "COPILOT_API_URL") }}
{{- $declared = true }}
{{- end }}
{{- end }}
{{- if not $declared }}
- name: RASA_PRO_URL
  value: {{ printf "http://%s:%v" (include "studio.rasaPro.fullname" .) .Values.rasaPro.service.port | quote }}
{{- end }}
{{- end }}
{{- end -}}


{{/*
"true" when the app container gets a non-empty Rasa Pro URL, by Studio's own
rule: RASA_PRO_URL, else MS_API_URL or COPILOT_API_URL, else the bundled Rasa Pro.
Context is the root.
*/}}
{{- define "studio.app.rasaProEnabled" -}}
{{- $set := dict -}}
{{- range (.Values.app.env | default list) -}}
{{- $_ := set $set .name (not (empty (or .value .valueFrom))) -}}
{{- end -}}
{{- $enabled := .Values.rasaPro.enabled -}}
{{- if hasKey $set "RASA_PRO_URL" -}}
{{- $enabled = get $set "RASA_PRO_URL" -}}
{{- else if or (hasKey $set "MS_API_URL") (hasKey $set "COPILOT_API_URL") -}}
{{- $enabled = or (get $set "MS_API_URL" | default false) (get $set "COPILOT_API_URL" | default false) -}}
{{- end -}}
{{- $enabled | toString -}}
{{- end -}}
