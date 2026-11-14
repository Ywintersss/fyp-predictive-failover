{{/*
Guards, checked on every render (D64 and D79 patterns):
  1. The release namespace must be `wallet`.
  2. services.image.digest must be `sha256:` plus 64 hex characters.
  3. dbReset.replicas must be a whole number, 0 or more. No default: the
     replica count db-reset waits for is a fact about the cluster (D190).
*/}}
{{- define "wallet.guards" -}}
{{- if ne .Release.Namespace "wallet" -}}
{{- fail (printf "wallet must be installed into namespace 'wallet' (got '%s'). Run infra/scripts/create-wallet-secrets.sh, then pass -n wallet." .Release.Namespace) -}}
{{- end -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" (toString .Values.services.image.digest)) -}}
{{- fail (printf "services.image.digest must be sha256: followed by 64 hex characters (got '%s'). Pin it with infra/scripts/pin-image.sh." (toString .Values.services.image.digest)) -}}
{{- end -}}
{{- $replicas := (.Values.dbReset | default dict).replicas -}}
{{- if or (kindIs "string" $replicas) (not (regexMatch "^[0-9]+$" (toString $replicas))) -}}
{{- fail (printf "dbReset.replicas must be a whole number, 0 or more (got '%v'). Set it per environment: the number of streaming replicas db-reset waits for (D190)." $replicas) -}}
{{- end -}}
{{- end -}}

{{/* Image reference pinned by index digest only (R5, D71). */}}
{{- define "wallet.image" -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}

{{/*
Common labels. `name` tells account, transaction and db-init apart;
`component` is `services` for the Deployments and `db-init` for the Job.
*/}}
{{- define "wallet.labels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ .component }}
app.kubernetes.io/part-of: fyp-predictive-failover
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version }}
{{- end -}}

{{/*
Labels for the Jobs and pods db-reset.sh makes from the db-reset CronJob.
`create job --from=cronjob` copies them; db-reset.sh selects on the name.
*/}}
{{- define "wallet.resetJobLabels" -}}
app.kubernetes.io/name: db-reset
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: db-reset
app.kubernetes.io/part-of: fyp-predictive-failover
{{- end -}}

{{- define "wallet.selectorLabels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end -}}

{{/*
Register values (D105, D114, D127, D175): written here, never in values.yaml,
so they cannot change per environment by accident (D107 note).
*/}}
{{- define "wallet.credentialsSecret" -}}wallet-db-credentials{{- end -}}
{{- define "wallet.poolHost" -}}pgbouncer.data.svc.cluster.local{{- end -}}
{{- define "wallet.poolPort" -}}6432{{- end -}}
{{- define "wallet.initHost" -}}haproxy.data.svc.cluster.local{{- end -}}
{{- define "wallet.initPort" -}}5000{{- end -}}
{{- define "wallet.accountUrl" -}}http://account.wallet.svc.cluster.local:8000{{- end -}}
{{- define "wallet.notificationUrl" -}}http://notification.wallet.svc.cluster.local:8000{{- end -}}
