{{/*
Guards, checked on every render (D64 and D79 patterns):
  1. The release namespace must be `experiment`.
  2. loadgen.image.digest must be `sha256:` plus 64 hex characters.
*/}}
{{- define "loadgen.guards" -}}
{{- if ne .Release.Namespace "experiment" -}}
{{- fail (printf "loadgen must be installed into namespace 'experiment' (got '%s'). The namespace comes from infra/manifests/namespace-experiment.yaml; pass -n experiment." .Release.Namespace) -}}
{{- end -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" (toString .Values.loadgen.image.digest)) -}}
{{- fail (printf "loadgen.image.digest must be sha256: followed by 64 hex characters (got '%s'). Pin it with infra/scripts/pin-image.sh." (toString .Values.loadgen.image.digest)) -}}
{{- end -}}
{{- end -}}

{{/* Image reference pinned by index digest only (R5, D71). */}}
{{- define "loadgen.image" -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}

{{/* Common labels. */}}
{{- define "loadgen.labels" -}}
app.kubernetes.io/name: loadgen
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: loadgen
app.kubernetes.io/part-of: fyp-predictive-failover
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end -}}

{{- define "loadgen.selectorLabels" -}}
app.kubernetes.io/name: loadgen
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/*
Register values (D180, D184): written here, never in values.yaml, so they
cannot change per environment by accident (D107 note).
*/}}
{{- define "loadgen.port" -}}8080{{- end -}}
{{- define "loadgen.runsDir" -}}/runs{{- end -}}
{{/* Covers the server's 20 s stop wait on SIGTERM plus the final manifest write. */}}
{{- define "loadgen.gracePeriod" -}}30{{- end -}}
