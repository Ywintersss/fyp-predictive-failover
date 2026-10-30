{{/*
Guards, checked on every render (D64 and D79 patterns):
  1. The release namespace must be `data`.
  2. Every image digest must be `sha256:` plus 64 hex characters.
*/}}
{{- define "db-routing.guards" -}}
{{- if ne .Release.Namespace "data" -}}
{{- fail (printf "db-routing must be installed into namespace 'data' (got '%s'). Run infra/scripts/create-wallet-secrets.sh, then pass -n data." .Release.Namespace) -}}
{{- end -}}
{{- range $name, $img := dict "haproxy" .Values.haproxy.image "pgbouncer" .Values.pgbouncer.image -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" (toString $img.digest)) -}}
{{- fail (printf "%s.image.digest must be sha256: followed by 64 hex characters (got '%s'). Pin it with infra/scripts/pin-image.sh." $name (toString $img.digest)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* Image reference pinned by index digest only (R5, D71). */}}
{{- define "db-routing.image" -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}

{{/* Common labels. `component` tells HAProxy and PgBouncer objects apart. */}}
{{- define "db-routing.labels" -}}
app.kubernetes.io/name: {{ .component }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: routing
app.kubernetes.io/part-of: fyp-predictive-failover
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version }}
{{- end -}}

{{- define "db-routing.selectorLabels" -}}
app.kubernetes.io/name: {{ .component }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end -}}
