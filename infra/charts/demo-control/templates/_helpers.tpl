{{/*
Guards, checked on every render (D64 and D79 patterns):
  1. The release namespace must be `experiment`.
  2. demoControl.image.digest must be `sha256:` plus 64 hex characters.
  3. cluster must be kind or eks (FYP_CLUSTER, D383).
*/}}
{{- define "demoControl.guards" -}}
{{- if ne .Release.Namespace "experiment" -}}
{{- fail (printf "demo-control must be installed into namespace 'experiment' (got '%s'); pass -n experiment." .Release.Namespace) -}}
{{- end -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" (toString .Values.demoControl.image.digest)) -}}
{{- fail (printf "demoControl.image.digest must be sha256: followed by 64 hex characters (got '%s'). Pin it with infra/scripts/pin-image.sh." (toString .Values.demoControl.image.digest)) -}}
{{- end -}}
{{- if not (has (toString .Values.cluster) (list "kind" "eks")) -}}
{{- fail (printf "cluster must be kind or eks (got '%s'); it is FYP_CLUSTER for demo-run.sh." (toString .Values.cluster)) -}}
{{- end -}}
{{- end -}}

{{/* Image reference pinned by index digest only (R5, D71). */}}
{{- define "demoControl.image" -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}

{{- define "demoControl.labels" -}}
app.kubernetes.io/name: demo-control
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: demo-control
app.kubernetes.io/part-of: fyp-predictive-failover
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end -}}

{{- define "demoControl.selectorLabels" -}}
app.kubernetes.io/name: demo-control
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/*
Register values, written here and never in values files:
  port 8080 (plan 9.2); the key file /var/run/demo-key/key (D378);
  the evidence folder /opt/fyp/docs/evidence/demo (plan 5.1);
  the grace period 280 s = uvicorn's 40 s + the 210 s wait for demo-run.sh's
  trap + a 30 s margin (ruling P6; demo_control/main.py POD_GRACE_S).
*/}}
{{- define "demoControl.port" -}}8080{{- end -}}
{{- define "demoControl.keyDir" -}}/var/run/demo-key{{- end -}}
{{- define "demoControl.evidenceDir" -}}/opt/fyp/docs/evidence/demo{{- end -}}
{{- define "demoControl.gracePeriod" -}}280{{- end -}}
