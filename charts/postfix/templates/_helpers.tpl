{{/*
Expand the name of the chart.
*/}}
{{- define "postfix.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "postfix.fullname" -}}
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
{{- define "postfix.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "postfix.labels" -}}
helm.sh/chart: {{ include "postfix.chart" . }}
{{ include "postfix.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "postfix.selectorLabels" -}}
app.kubernetes.io/name: {{ include "postfix.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "postfix.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "postfix.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
The Logstash servers filebeat sends to, as YAML: {destinations: [...]}.
Use it as (include "postfix.filebeatDestinations" . | fromYaml).destinations.

Each entry of .Values.filebeat.destinations gets its own filebeat sidecar,
so every destination receives every log line. When the list is empty, the
older single-server values (logstashHost, logstashPort, tlsCA) make one
destination named "logstash", rendered as before.

Fills in the defaults (port 5044, ssl.verificationMode full) and fails the
render on a missing or repeated name or a missing host.
*/}}
{{- define "postfix.filebeatDestinations" -}}
{{- $fb := .Values.filebeat -}}
{{- $in := $fb.destinations | default list -}}
{{- if not $in -}}
{{- $ssl := dict "enabled" false -}}
{{- if $fb.tlsCA -}}
{{- /* the old values verified the CA but not the hostname */ -}}
{{- $ssl = dict "enabled" true "verificationMode" "certificate" "ca" $fb.tlsCA -}}
{{- end -}}
{{- $in = list (dict "name" "logstash" "host" $fb.logstashHost "port" $fb.logstashPort "ssl" $ssl) -}}
{{- end -}}
{{- $out := list -}}
{{- $seen := dict -}}
{{- range $i, $d := $in -}}
{{- $name := required (printf "filebeat.destinations[%d].name is required" $i) $d.name | toString -}}
{{- /* names the sidecar (filebeat-<name>) and its volumes (filebeat-<name>-tls), which must be DNS labels */ -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]{0,38}[a-z0-9])?$" $name) -}}
{{- fail (printf "filebeat.destinations[%d].name %q must be lowercase letters, digits and '-', at most 40 characters" $i $name) -}}
{{- end -}}
{{- if hasKey $seen $name -}}
{{- fail (printf "filebeat.destinations: the name %q is used twice" $name) -}}
{{- end -}}
{{- $_ := set $seen $name true -}}
{{- $host := required (printf "filebeat.destinations[%d] (%s): host is required" $i $name) $d.host -}}
{{- $ssl := deepCopy ($d.ssl | default dict) -}}
{{- $_ := set $ssl "enabled" (eq (toString (default false $ssl.enabled)) "true") -}}
{{- if not $ssl.verificationMode -}}{{- $_ := set $ssl "verificationMode" "full" -}}{{- end -}}
{{- if not (has $ssl.verificationMode (list "full" "strict" "certificate" "none")) -}}
{{- fail (printf "filebeat.destinations[%d] (%s): ssl.verificationMode must be full, strict, certificate or none" $i $name) -}}
{{- end -}}
{{- if and $ssl.existingSecret (not $ssl.enabled) -}}
{{- fail (printf "filebeat.destinations[%d] (%s): ssl.existingSecret needs ssl.enabled: true" $i $name) -}}
{{- end -}}
{{- $o := dict "name" $name "host" $host "port" ($d.port | default 5044) "ssl" $ssl -}}
{{- $out = append $out $o -}}
{{- end -}}
{{- toYaml (dict "destinations" $out) -}}
{{- end -}}

{{/*
The filebeat inputs, the same for every destination
*/}}
{{- define "postfix.filebeatInputs" -}}
filebeat.inputs:
- type: filestream
  tags:
    {{- with .Values.filebeat.logstashTags }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
  id: postfix
  enabled: true
  paths:
    {{- with .Values.filebeat.filePaths }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
  processors:
  - add_fields:
      target: ''
      fields:
        hostname: "{{ .Values.filebeat.loggingHostname }}"
{{- end }}

{{/*
The names of a map of Postfix lookup tables (transport_maps, relay_domains
and the like), joined with ", " in a fixed order: by each table's `order`
(default 0, lowest first), then by name. Postfix searches the tables in the
order listed, and for transport_maps the first match wins. Plain `keys`
would list them in a different, random order at every render.
*/}}
{{- define "postfix.lookupTables" -}}
{{- $sorted := list -}}
{{- range $name, $table := . -}}
{{- $order := 0 -}}
{{- if and (kindIs "map" $table) (hasKey $table "order") -}}
{{- $order = int $table.order -}}
{{- end -}}
{{- /* fixed-width sort key, so sortAlpha orders by number and then name */ -}}
{{- $sorted = append $sorted (printf "%010d|%s" (add $order 1000000000) $name) -}}
{{- end -}}
{{- $names := list -}}
{{- range sortAlpha $sorted -}}
{{- $names = append $names (substr 11 (len .) .) -}}
{{- end -}}
{{- join ", " $names -}}
{{- end }}
