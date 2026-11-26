{{/*
Guards, checked on every render (D64 and D79 patterns):
  1. The release namespace must be `monitoring`.
  2. Every image digest must be `sha256:` plus 64 hex characters.
*/}}
{{- define "observability.guards" -}}
{{- if ne .Release.Namespace "monitoring" -}}
{{- fail (printf "observability must be installed into namespace 'monitoring' (got '%s'). Run infra/scripts/create-grafana-secret.sh, then pass -n monitoring." .Release.Namespace) -}}
{{- end -}}
{{- range $name, $img := dict "prometheus" .Values.prometheus.image "grafana" .Values.grafana.image "postgresExporter" .Values.postgresExporter.image -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" (toString $img.digest)) -}}
{{- fail (printf "%s.image.digest must be sha256: followed by 64 hex characters (got '%s'). Set it in values-local.yaml." $name (toString $img.digest)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* Image reference pinned by index digest only (R5, D71). */}}
{{- define "observability.image" -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}

{{/* Common labels. `component` tells Prometheus and Grafana objects apart. */}}
{{- define "observability.labels" -}}
app.kubernetes.io/name: {{ .component }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/part-of: fyp-predictive-failover
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version }}
{{- end -}}

{{- define "observability.selectorLabels" -}}
app.kubernetes.io/name: {{ .component }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end -}}
