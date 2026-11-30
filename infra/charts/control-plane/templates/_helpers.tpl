{{/*
Guards, checked on every render (D64 and D79 patterns):
  1. The release namespace must be `experiment`.
  2. controlPlane.image.digest must be `sha256:` plus 64 hex characters.
  3. params must name params_id, window_s and both live signals (repl_lag,
     write_mean; D305, corrections 32 and 33); the program refuses anything
     else D261 forbids (c > b, weights, any other signal set) at start.
*/}}
{{- define "cp.guards" -}}
{{- if ne .Release.Namespace "experiment" -}}
{{- fail (printf "control-plane must be installed into namespace 'experiment' (got '%s'). The namespace comes from infra/manifests/namespace-experiment.yaml; pass -n experiment." .Release.Namespace) -}}
{{- end -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" (toString .Values.controlPlane.image.digest)) -}}
{{- fail (printf "controlPlane.image.digest must be sha256: followed by 64 hex characters (got '%s'). Pin it with infra/scripts/pin-image.sh." (toString .Values.controlPlane.image.digest)) -}}
{{- end -}}
{{- range $k := list "params_id" "window_s" "repl_lag" "write_mean" -}}
{{- if not (hasKey $.Values.params $k) -}}
{{- fail (printf "params.%s is missing: set the parameter set in values-local.yaml or values-eks.yaml" $k) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* Image reference pinned by index digest only (R5, D71). */}}
{{- define "cp.image" -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}

{{- define "cp.labels" -}}
app.kubernetes.io/name: control-plane
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: control-plane
app.kubernetes.io/part-of: fyp-predictive-failover
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end -}}

{{- define "cp.selectorLabels" -}}
app.kubernetes.io/name: control-plane
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/* Fixed by the register (D96, D265), never per environment. */}}
{{- define "cp.port" -}}8080{{- end -}}
{{- define "cp.dataDir" -}}/data{{- end -}}
{{- define "cp.paramsDir" -}}/etc/control-plane{{- end -}}

{{/* The parameter file, as the program reads it (settings.py). */}}
{{- define "cp.paramsJson" -}}
{{- toPrettyJson .Values.params -}}
{{- end -}}
