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
