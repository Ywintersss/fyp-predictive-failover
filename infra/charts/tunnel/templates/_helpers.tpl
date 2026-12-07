{{/*
Guards, checked on every render (D64 and D79 patterns):
  1. The release namespace must be `ingress`.
  2. tunnel.image.digest must be `sha256:` plus 64 hex characters.
*/}}
{{- define "tunnel.guards" -}}
{{- if ne .Release.Namespace "ingress" -}}
{{- fail (printf "tunnel must be installed into namespace 'ingress' (got '%s'). The namespace comes from infra/manifests/namespace-ingress.yaml; pass -n ingress." .Release.Namespace) -}}
{{- end -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" (toString .Values.tunnel.image.digest)) -}}
{{- fail (printf "tunnel.image.digest must be sha256: followed by 64 hex characters (got '%s')." (toString .Values.tunnel.image.digest)) -}}
{{- end -}}
{{- end -}}

{{/* Image reference pinned by index digest only (R5, D71). */}}
{{- define "tunnel.image" -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}

{{/* Common labels. */}}
{{- define "tunnel.labels" -}}
app.kubernetes.io/name: tunnel
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: tunnel
app.kubernetes.io/part-of: fyp-predictive-failover
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end -}}

{{- define "tunnel.selectorLabels" -}}
app.kubernetes.io/name: tunnel
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/*
Fixed values: written here, never in values.yaml, so they cannot change per
environment by accident (D107 note). tunnel-up.sh creates the Secret under
this name and key.
*/}}
{{- define "tunnel.secretName" -}}tunnel-token{{- end -}}
{{- define "tunnel.secretKey" -}}token{{- end -}}
{{- define "tunnel.metricsPort" -}}2000{{- end -}}
