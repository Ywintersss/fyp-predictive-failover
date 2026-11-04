#!/usr/bin/env bash
# Probes the wallet services from inside the cluster (D177). Each mode starts
# one short-lived pod in namespace `experiment` on the SAME image the running
# Deployments use, runs a Python program from infra/scripts/wallet-check/, and
# deletes the pod when the mode ends (also on Ctrl-C).
#
#   transfer                 one T1 (seed 1 -> seed 2, RM 1.00), then the stored
#                            row read back through wallet_rw as wallet_writer
#   hold [SECONDS]           one held connection to PgBouncer wallet_ro as
#                            wallet_reader, queried every 0.25 s (default 90 s)
#   burst [RATE] [SECONDS]   T1 at RATE/s for SECONDS (defaults 5 and 90), then
#                            reconciliation and exit check 5's verdict; also
#                            compares the services' pod UIDs and restart counts
#                            before and after (criterion 5)
#
# The probe pod copies its placement, pod and container security settings and
# resources from the running `transaction` Deployment (D173, D175), so kind's
# control-plane placement lives only in the chart's values-local.yaml.
#
# Passwords: read here from wallet/wallet-db-credentials and written to the
# pod's stdin. Never a command argument, an --env value, a local file or
# printed. The probes never touch S1 or any health path (brief rule 10).
#
# Results are kind timings, not measurements (D59).
#
# Kubeconfig (D144 item 7): uses KUBECONFIG if set, otherwise a private
# kubeconfig for kind cluster `fyp`, so it never touches another context.
#
# Usage (from anywhere inside the repo):
#   infra/scripts/wallet-check.sh transfer|hold [SECONDS]|burst [RATE] [SECONDS]
set -euo pipefail

CLUSTER="fyp"
WALLET_NS="wallet"
PROBE_NS="experiment"
SECRET="wallet-db-credentials"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { die "usage: $0 transfer | hold [SECONDS] | burst [RATE] [SECONDS]"; }

MODE="${1:-}"
case "${MODE}" in
  transfer) [[ $# -eq 1 ]] || usage; ARGS=(); KEY=writer-password ;;
  hold)     [[ $# -le 2 ]] || usage; ARGS=("${2:-90}"); KEY=reader-password ;;
  burst)    [[ $# -le 3 ]] || usage; ARGS=("${2:-5}" "${3:-90}"); KEY=writer-password ;;
  *) usage ;;
esac
for a in "${ARGS[@]}"; do
  [[ "${a}" =~ ^[1-9][0-9]*$ ]] || die "arguments must be positive whole numbers, got '${a}'"
done

for tool in kubectl jq base64 git; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done

HERE="$(git rev-parse --show-toplevel)/infra/scripts/wallet-check"
PROGRAM="${HERE}/${MODE}.py"
[[ -f "${PROGRAM}" ]] || die "missing ${PROGRAM}"

# ---------------------------------------------------------------- kubeconfig
WORK="$(umask 077 && mktemp -d)"
POD=""
# shellcheck disable=SC2317  # called only from the EXIT trap below
cleanup() {
  if [[ -n "${POD}" ]]; then
    kubectl -n "${PROBE_NS}" delete pod "${POD}" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  fi
  rm -rf "${WORK}"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
if [[ -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
echo "Kubernetes context: $(kubectl config current-context)" >&2

# ---------------------------------------------------------------- image and pod settings
kubectl -n "${WALLET_NS}" get deploy transaction -o json > "${WORK}/deploy.json" \
  || die "no Deployment transaction in namespace ${WALLET_NS}"
IMAGE="$(jq -r '.spec.template.spec.containers[0].image' "${WORK}/deploy.json")"
[[ "${IMAGE}" == *@sha256:* ]] || die "the transaction Deployment's image is not pinned by digest: ${IMAGE}"

POD="wallet-check-${MODE}-$(date +%H%M%S)-${RANDOM}"
# Strategic merge into the pod kubectl run builds; the container is matched by name.
jq --arg name "${POD}" '.spec.template.spec as $p | {
  apiVersion: "v1",
  spec: {
    automountServiceAccountToken: false,
    enableServiceLinks: false,
    nodeSelector: ($p.nodeSelector // {}),
    tolerations: ($p.tolerations // []),
    securityContext: $p.securityContext,
    containers: [{
      name: $name,
      securityContext: $p.containers[0].securityContext,
      resources: $p.containers[0].resources
    }]
  }
}' "${WORK}/deploy.json" > "${WORK}/overrides.json"

# One line on stdout: the password for KEY. Straight from the Secret into the pipe.
password_line() {
  kubectl -n "${WALLET_NS}" get secret "${SECRET}" -o go-template="{{index .data \"${KEY}\"}}" | base64 -d
  echo
}

# "name uid restarts" for the two services' pods (criterion 5 of exit check 5).
service_pods() {
  kubectl -n "${WALLET_NS}" get pods -l app.kubernetes.io/component=services \
    -o go-template='{{range .items}}{{.metadata.name}} {{.metadata.uid}} {{range .status.containerStatuses}}{{.restartCount}}{{end}}{{"\n"}}{{end}}' \
    | sort
}

echo "image: ${IMAGE}" >&2
echo "probe pod: ${PROBE_NS}/${POD}, ${MODE} ${ARGS[*]:-}" >&2
if [[ "${MODE}" == burst ]]; then
  service_pods > "${WORK}/pods.before"
  echo "-- services' pods before (name uid restarts)"; cat "${WORK}/pods.before"
fi

set +e
password_line | kubectl run "${POD}" -n "${PROBE_NS}" \
  --image="${IMAGE}" --restart=Never --rm -i --quiet \
  --labels="app.kubernetes.io/name=wallet-check,app.kubernetes.io/part-of=fyp-predictive-failover" \
  --override-type=strategic --overrides="$(cat "${WORK}/overrides.json")" \
  --command -- python -I -c "$(cat "${PROGRAM}")" "${ARGS[@]}"
rc=$?
set -e

if [[ "${MODE}" == burst ]]; then
  service_pods > "${WORK}/pods.after"
  echo "-- services' pods after (name uid restarts)"; cat "${WORK}/pods.after"
  if cmp -s "${WORK}/pods.before" "${WORK}/pods.after"; then
    echo "criterion 5 pod UIDs and restart counts unchanged: ok"
  else
    echo "criterion 5 pod UIDs and restart counts unchanged: FAIL"
    rc=1
  fi
  echo "criterion 6: run infra/scripts/routing-check.sh pgbouncer next"
fi

# Brief Section 6 item 14: nothing may be left behind in the probe namespace.
kubectl -n "${PROBE_NS}" delete pod "${POD}" --ignore-not-found --wait=true >/dev/null 2>&1 || true
POD=""
left="$(kubectl -n "${PROBE_NS}" get pods -l app.kubernetes.io/name=wallet-check -o name)"
if [[ -n "${left}" ]]; then
  echo "WARNING: probe pods left in ${PROBE_NS}: ${left}" >&2
else
  echo "probe namespace ${PROBE_NS}: no wallet-check pods left" >&2
fi
exit "${rc}"
