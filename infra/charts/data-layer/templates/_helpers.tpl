{{/*
D76: the data layer lives in namespace "data". etcd peer URLs and Patroni's
etcd3 hosts are DNS names that contain the namespace, so installing anywhere
else would build a cluster that cannot find itself. Fail early instead.
*/}}
{{- define "data-layer.guardNamespace" -}}
{{- if ne .Release.Namespace "data" -}}
{{- fail (printf "data-layer must be installed into namespace \"data\" (D76), got %q. Use: -n data --create-namespace" .Release.Namespace) -}}
{{- end -}}
{{- end -}}

{{/* Image reference pinned by digest. "repo:tag@sha256:..." keeps the tag readable; the digest decides what is pulled. */}}
{{- define "data-layer.image" -}}
{{- if not .digest -}}
{{- fail (printf "image %s has no digest set; every image is pulled by digest (R5)" .repository) -}}
{{- end -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" .digest) -}}
{{- fail (printf "digest for %s must be sha256: followed by 64 hex characters, got %q" .repository .digest) -}}
{{- end -}}
{{- if .tag -}}
{{- printf "%s:%s@%s" .repository .tag .digest -}}
{{- else -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}
{{- end -}}

{{- define "data-layer.commonLabels" -}}
app.kubernetes.io/part-of: data-layer
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end -}}

{{- define "data-layer.etcd.selectorLabels" -}}
app.kubernetes.io/name: etcd
app.kubernetes.io/component: dcs
{{- end -}}

{{/* Fully qualified peer name for member i, e.g. etcd-0.etcd.data.svc.cluster.local */}}
{{- define "data-layer.etcd.memberHost" -}}
{{- printf "etcd-%d.etcd.%s.svc.cluster.local" .i .ns -}}
{{- end -}}

{{/* etcd-0=http://etcd-0.etcd.data.svc.cluster.local:2380,etcd-1=... */}}
{{- define "data-layer.etcd.initialCluster" -}}
{{- $ns := .Release.Namespace -}}
{{- $members := list -}}
{{- range $i := until (int .Values.etcd.replicas) -}}
{{- $host := include "data-layer.etcd.memberHost" (dict "i" $i "ns" $ns) -}}
{{- $members = append $members (printf "etcd-%d=http://%s:2380" $i $host) -}}
{{- end -}}
{{- join "," $members -}}
{{- end -}}

{{/* Client endpoints for etcdctl and PATRONI_ETCD3_HOSTS: host:2379,host:2379,... */}}
{{- define "data-layer.etcd.clientHosts" -}}
{{- $ns := .Release.Namespace -}}
{{- $hosts := list -}}
{{- range $i := until (int .Values.etcd.replicas) -}}
{{- $hosts = append $hosts (printf "%s:2379" (include "data-layer.etcd.memberHost" (dict "i" $i "ns" $ns))) -}}
{{- end -}}
{{- join "," $hosts -}}
{{- end -}}

{{- define "data-layer.patroni.selectorLabels" -}}
app.kubernetes.io/name: patroni
app.kubernetes.io/component: database
{{- end -}}
