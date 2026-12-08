#!/usr/bin/env bash
# Runs the Experiment Control API on the laptop (plan 10.3, D365's fallback),
# with the second cloudflared connector (tunnel fyp-laptop) beside it. The
# user runs it in their own terminal; Ctrl-C stops both.
#
#   1. checks ~/.fyp-demo-key and ~/.fyp-laptop-tunnel-token: regular files,
#      not empty, owned by you, mode 600 or tighter, the expected shape. Their
#      content is never printed;
#   2. tools: kubectl, uv, timeout, setsid, and cloudflared (not installed in
#      WSL by default: install it first);
#   3. reaches the target cluster:
#        kind  a private kubeconfig from `kind get kubeconfig --name fyp`
#        eks   lab_guard, ~/.kube/fyp-eks, an *.eks.amazonaws.com API server
#   4. refuses while deploy/demo-control in that cluster has more than 0
#      replicas, or still has pods (two APIs must never drive one cluster,
#      plan 5.2 rule 3), and says how to scale it to 0. A failed read refuses;
#   5. `uv sync --frozen` in infra/demo, then starts the API
#      (DEMO_TARGET=<target>, FYP_CLUSTER=<target>, 127.0.0.1:8090) and
#      `cloudflared tunnel --no-autoupdate run` with the token in TUNNEL_TOKEN
#      (read from the file into the child's environment only: never on a
#      command line, in a log or on the terminal). Each in its own session, so
#      Ctrl-C reaches only this script;
#   6. on Ctrl-C, SIGTERM, or either child ending: SIGTERM to the API first and
#      a wait of up to DEMO_LOCAL_API_WAIT_S (280 s: uvicorn's 40 s, the API's
#      210 s wait for demo-run.sh's trap, 30 s margin; ruling P6), then SIGTERM
#      to cloudflared and up to 10 s. Never SIGKILL: an API still running after
#      the wait is reported with its pid and left alone.
#
# Switching modes is a Cloudflare dashboard change (move the fyp-control
# hostname from tunnel fyp-cluster to fyp-laptop and back, plan 10.3).
# cloudflared's output goes to docs/evidence/demo-local/<utc>-cloudflared.log;
# the API logs to this terminal. On eks, step 3 and the API's own recovery
# checks call AWS, so the user runs this; Claude Code only against fakes.
#
# Exit: 0 stopped by Ctrl-C or SIGTERM; 1 refused, or a child ended by itself;
# 2 usage. Usage: infra/scripts/demo-control-local.sh kind|eks
set -euo pipefail

usage() { echo "usage: $0 kind|eks" >&2; exit 2; }
[[ $# -eq 1 ]] || usage
TARGET="$1"
case "${TARGET}" in kind|eks) ;; *) usage ;; esac

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"

KEY_FILE="${HOME}/.fyp-demo-key"
TOKEN_FILE="${HOME}/.fyp-laptop-tunnel-token"
KIND_CLUSTER=fyp
PORT=8090
DEMO_DIR="${REPO_ROOT}/infra/demo"
LOG_DIR="${REPO_ROOT}/docs/evidence/demo-local"
: "${DEMO_LOCAL_API_WAIT_S:=280}"
: "${DEMO_LOCAL_CF_WAIT_S:=10}"

WORK="$(mktemp -d)"
chmod 700 "${WORK}"
API_PID="" CF_PID=""
trap 'rm -rf -- "${WORK}"' EXIT

# ---------------------------------------------------------------- 1. files
step "1/6 ${KEY_FILE} and ${TOKEN_FILE}"
secret_file_check() { # path label hint
  local f="$1" mode owner
  [[ -f "${f}" ]] || die "$2 ${f} not found ($3); nothing started"
  [[ -s "${f}" ]] || die "$2 ${f} is empty ($3); nothing started"
  owner="$(stat -c %u -- "${f}")"
  [[ "${owner}" == "$(id -u)" ]] || die "$2 ${f} is not owned by you; nothing started"
  mode="$(stat -c %a -- "${f}")"
  (( (8#${mode} & 8#077) == 0 )) || die "$2 ${f} has mode ${mode}; run chmod 600 ${f} first; nothing started"
}
secret_file_check "${KEY_FILE}" "demo key file" "run infra/scripts/demo-key.sh new in your own terminal"
secret_file_check "${TOKEN_FILE}" "laptop tunnel token file" \
  "copy the token of tunnel fyp-laptop from the Cloudflare dashboard into it, mode 600"
tr -d '[:space:]' < "${KEY_FILE}" | grep -qE '^[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}$' \
  || die "${KEY_FILE} is not in the demo-key.sh format; run infra/scripts/demo-key.sh new; its content is not shown; nothing started"
tr -d '[:space:]' < "${TOKEN_FILE}" | grep -qE '^[A-Za-z0-9+/=_-]{40,}$' \
  || die "${TOKEN_FILE} does not look like a tunnel token (one line of base64, 40 characters or more); its content is not shown; nothing started"
echo "both files present, mode 600 or tighter, expected shape (content not shown)"

# ---------------------------------------------------------------- 2. tools
step "2/6 Tools"
command -v cloudflared > /dev/null \
  || die "cloudflared not found on PATH; install it in WSL first (it is not installed by default); nothing started"
need_tools kubectl uv timeout setsid stat

# ---------------------------------------------------------------- 3. target
step "3/6 Target cluster: ${TARGET}"
if [[ "${TARGET}" == kind ]]; then
  need_tools kind
  kind get kubeconfig --name "${KIND_CLUSTER}" > "${WORK}/kind-kubeconfig" \
    || die "kind get kubeconfig --name ${KIND_CLUSTER} failed; nothing started"
  export KUBECONFIG="${WORK}/kind-kubeconfig"
  echo "Kubernetes: kind cluster ${KIND_CLUSTER}, API server $(kube_server)"
else
  need_tools aws
  lab_guard
  use_eks_kubeconfig
  require_eks_context
fi

# ---------------------------------------------------------------- 4. in-cluster API
step "4/6 deploy/demo-control in ${TARGET} must have 0 replicas and no pods"
rc=0
reps="$(timeout 30 kubectl -n experiment get deployment demo-control --ignore-not-found \
  -o 'jsonpath={.spec.replicas} {.status.replicas}' 2> "${WORK}/err")" || rc=$?
[[ "${rc}" -eq 0 ]] \
  || die "could not read deploy/demo-control on ${TARGET} (kubectl exit ${rc}: $(head -n 1 "${WORK}/err" | cut -c1-160)); nothing started"
read -r spec_reps status_reps <<< "${reps} "
if [[ -z "${spec_reps}" && -z "${status_reps}" ]]; then
  echo "deploy/demo-control: not installed"
elif [[ "${spec_reps:-0}" != 0 ]]; then
  die "deploy/demo-control on ${TARGET} has ${spec_reps} replica(s); two APIs must never drive one cluster. Scale it to 0 first: kubectl -n experiment scale deployment/demo-control --replicas=0 (on eks with KUBECONFIG=\$HOME/.kube/fyp-eks); nothing started"
elif [[ "${status_reps:-0}" != 0 ]]; then
  die "deploy/demo-control on ${TARGET} is scaled to 0 but still has ${status_reps} pod(s); a run may be ending (up to 280 s). Wait and rerun; nothing started"
else
  echo "deploy/demo-control: 0 replicas, no pods"
fi

# ---------------------------------------------------------------- 5. start
step "5/6 Start the API (127.0.0.1:${PORT}) and cloudflared"
(cd "${DEMO_DIR}" && uv sync --frozen -q) || die "uv sync --frozen in infra/demo failed; nothing started"
[[ -x "${DEMO_DIR}/.venv/bin/demo-control" ]] || die "${DEMO_DIR}/.venv/bin/demo-control not found after uv sync; nothing started"
mkdir -p "${LOG_DIR}"
CF_LOG="${LOG_DIR}/$(date -u +%Y%m%dT%H%M%SZ)-cloudflared.log"

stopping=0
# Stops the API first and waits for it (a run's trap may need minutes), then cloudflared.
stop_all() {
  local i
  [[ "${stopping}" -eq 0 ]] || return 0
  stopping=1
  trap '' INT TERM
  if [[ -n "${API_PID}" ]] && kill -0 "${API_PID}" 2> /dev/null; then
    echo "Stopping the API (pid ${API_PID}); waiting up to ${DEMO_LOCAL_API_WAIT_S} s for a run in progress to end"
    kill -TERM "${API_PID}" 2> /dev/null || true
    for (( i = 0; i < DEMO_LOCAL_API_WAIT_S * 10; i++ )); do
      kill -0 "${API_PID}" 2> /dev/null || break
      sleep 0.1
    done
    if kill -0 "${API_PID}" 2> /dev/null; then
      echo "WARNING: the API (pid ${API_PID}) is still running after ${DEMO_LOCAL_API_WAIT_S} s; left alone (never SIGKILL). cloudflared is stopped next."
    else
      echo "API stopped"
    fi
  fi
  if [[ -n "${CF_PID}" ]] && kill -0 "${CF_PID}" 2> /dev/null; then
    echo "Stopping cloudflared (pid ${CF_PID})"
    kill -TERM "${CF_PID}" 2> /dev/null || true
    for (( i = 0; i < DEMO_LOCAL_CF_WAIT_S * 10; i++ )); do
      kill -0 "${CF_PID}" 2> /dev/null || break
      sleep 0.1
    done
    kill -0 "${CF_PID}" 2> /dev/null && echo "WARNING: cloudflared (pid ${CF_PID}) is still running; left alone" || echo "cloudflared stopped"
  fi
}
# shellcheck disable=SC2317  # called only from the trap below
on_signal() { echo; echo "Signal received"; stop_all; exit 0; }
trap on_signal INT TERM

env DEMO_TARGET="${TARGET}" FYP_CLUSTER="${TARGET}" DEMO_BIND=127.0.0.1 DEMO_PORT="${PORT}" \
  FYP_REPO_ROOT="${REPO_ROOT}" \
  setsid "${DEMO_DIR}/.venv/bin/demo-control" < /dev/null &
API_PID=$!
echo "API: pid ${API_PID}, http://127.0.0.1:${PORT} (DEMO_TARGET=${TARGET})"

# The token reaches cloudflared only through its environment.
TUNNEL_TOKEN="$(tr -d '[:space:]' < "${TOKEN_FILE}")"
export TUNNEL_TOKEN
setsid cloudflared tunnel --no-autoupdate run < /dev/null > "${CF_LOG}" 2>&1 &
CF_PID=$!
unset TUNNEL_TOKEN
echo "cloudflared: pid ${CF_PID}, log ${CF_LOG#"${REPO_ROOT}/"}"

# ---------------------------------------------------------------- 6. wait
step "6/6 Running; Ctrl-C stops the API first, then cloudflared"
rc=0
wait -n "${API_PID}" "${CF_PID}" || rc=$?
if kill -0 "${API_PID}" 2> /dev/null; then who=cloudflared; else who=API; fi
echo "ERROR: the ${who} ended by itself (exit ${rc}); stopping the other" >&2
stop_all
exit 1
