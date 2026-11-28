#!/usr/bin/env bash
# Offline tests of netchaos.sh (brief P6 Section 10 correction 25 item 4). No
# cluster: a fake kubectl (fake-bin/kubectl, a small state machine over a
# scenario directory), a fake timeout that logs its limit and a fake sleep
# that returns at once. netchaos.sh runs from a temporary copy of the repo
# layout, so its evidence files land there, never in the repository.
#
# Cases:
#   refusals      latency 0 and 51, duration 29 and 301, latency 2.5; a
#                 NetworkChaos already there; no leader; no member answers;
#                 an EKS server without FYP_TARGET=eks; FYP_TARGET=eks on a
#                 kind server; bad qdisc pod, bad delete name, usage. None
#                 makes a create call.
#   golden        apply 5 30 on leader patroni-1: the manifest equals
#                 golden-apply-5-30.yaml (the UTC stamp normalised); one
#                 create; both stamps, creationTimestamp and injected_at;
#                 evidence files written; every kubectl call under timeout 20
#   eks           FYP_TARGET=eks on an EKS server: create --validate=false
#   read retry    the list fails twice: two sleep 10, then the apply goes on
#   apply reset   create times out but the object exists: read back, one
#                 create only, the fault reported live, exit 1; create fails
#                 and the object is absent: readback=absent, one create, exit 1
#   not injected  a Failed event: printed with its message, exit 1
#   delete        waits (gone after 3 reads, sleep 2 between), then a clean
#                 qdisc: DELETE: CLEAN, exit 0; a netem qdisc left: exit 1;
#                 a name that does not exist: exit 1, no delete call
#   check         0 objects exit 0; 1 object exit 1
#   qdisc         netem=yes while an object exists
#   kernel-check  one exec on the node's daemon; the three commands printed
#
# Exit: 0 all pass; 1 a case failed. Usage: infra/scripts/tests/netchaos/run.sh [-v]
# ok() always returns 0, so `A && ok || bad` is if-then-else here (SC2015);
# the sed over a captured output reads clearer than an expansion (SC2001).
# shellcheck disable=SC2015,SC2001
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
VERBOSE=0
[[ "${1:-}" == "-v" ]] && VERBOSE=1
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
mkdir -p "${TMP}/repo/infra/scripts"
cp "${SCRIPTS}/netchaos.sh" "${TMP}/repo/infra/scripts/"
NC="${TMP}/repo/infra/scripts/netchaos.sh"
EVD="${TMP}/repo/docs/evidence/t25"
export NC_LOG="${TMP}/kubectl.log" NC_SCEN="${TMP}/scen"
KIND_SERVER="https://127.0.0.1:37191"
EKS_SERVER="https://ABCDEF0123.gr7.us-east-1.eks.amazonaws.com"
fail=0
ok()  { echo "PASS $*"; }
bad() { echo "FAIL $*"; fail=1; }

fresh() { # reset the scenario and the evidence folder
  rm -rf "${NC_SCEN}" "${EVD}"; mkdir -p "${NC_SCEN}/objects"; : > "${NC_LOG}"
  printf '%s' "${KIND_SERVER}" > "${NC_SCEN}/server"
}
put() { printf '%s\n' "$2" > "${NC_SCEN}/$1"; }
an_object() { # name target
  jq -n --arg n "$1" --arg t "$2" '{metadata: {name: $n, namespace: "data", creationTimestamp: "2026-11-28T09:00:00Z"},
    spec: {action: "delay", delay: {latency: "5ms"}, duration: "30s", selector: {pods: {data: [$t]}}}}' > "${NC_SCEN}/objects/$1.json"
}
run() { # [env...] -- args...   sets RC and OUT
  local envs=()
  while [[ "$1" != -- ]]; do envs+=("$1"); shift; done; shift
  env -u FYP_TARGET PATH="${HERE}/fake-bin:${PATH}" KUBECONFIG=/dev/null EV_TAG=t25 EV_DIR_NAME=t25 "${envs[@]}" \
    "${NC}" "$@" > "${TMP}/out" 2>&1
  RC=$?
  OUT="$(cat "${TMP}/out")"
  [[ "${VERBOSE}" -eq 1 ]] && sed 's/^/    | /' "${TMP}/out"
  return 0
}
creates() { grep -cE '^create ' "${NC_LOG}"; }
expect() { # label want_rc want_creates [text...]
  local label="$1" wrc="$2" wc="$3" t good=yes; shift 3
  [[ "${RC}" -eq "${wrc}" ]] || good=no
  [[ "$(creates)" -eq "${wc}" ]] || good=no
  for t in "$@"; do grep -qF -- "${t}" <<< "${OUT}" || { good=no; echo "    missing: ${t}"; }; done
  if [[ "${good}" == yes ]]; then
    ok "${label}: exit ${RC}, creates $(creates)$(grep -m1 '^ERROR' <<< "${OUT}" | sed 's/^/, /')"
  else
    bad "${label}: exit ${RC} (want ${wrc}), creates $(creates) (want ${wc})"; sed 's/^/    | /' <<< "${OUT}"
  fi
}

# ---------------------------------------------------------------- refusals
for a in "0 30" "51 30" "5 29" "5 301" "2.5 30"; do
  fresh; read -r -a aa <<< "${a}"; run -- apply "${aa[@]}"
  expect "refuse apply ${a}" 1 0 "nothing applied"
  [[ ! -s "${NC_LOG}" ]] && ok "refuse apply ${a}: no kubectl call" || bad "refuse apply ${a}: kubectl was called"
done
fresh; an_object p6kind-delay-5ms-old patroni-0; run -- apply 5 30
expect "refuse apply with a NetworkChaos present" 1 0 "a NetworkChaos already exists" "data/p6kind-delay-5ms-old"
fresh; put leader none; run -- apply 5 30
expect "refuse apply without one leader" 1 0 "does not show exactly one leader"
fresh; put leader down; run -- apply 5 30
expect "refuse apply when /cluster is unreadable" 1 0 "Patroni /cluster not readable"
[[ "$(grep -c '^sleep 10$' "${NC_LOG}")" -eq 2 ]] && ok "unreadable /cluster: 3 rounds, two sleep 10" || bad "unreadable /cluster: want two sleep 10"
fresh; put server "${EKS_SERVER}"; run -- apply 5 30
expect "refuse an EKS server without FYP_TARGET=eks" 1 0 "points at an EKS endpoint"
grep -q networkchaos "${NC_LOG}" && bad "EKS refusal read NetworkChaos" || ok "EKS refusal: no NetworkChaos read"
fresh; run FYP_TARGET=eks -- apply 5 30
expect "refuse FYP_TARGET=eks on a kind server" 1 0 "is not an EKS endpoint"
fresh; run -- qdisc etcd-0;          expect "refuse qdisc etcd-0" 1 0 "data/patroni-<n>"
fresh; run -- delete Bad_Name;       expect "refuse delete Bad_Name" 1 0 "not a NetworkChaos name"
fresh; run -- apply 5;               expect "usage" 2 0 "usage:"

# ---------------------------------------------------------------- golden apply
fresh; run -- apply 5 30
expect "apply 5 30" 0 1 "leader=patroni-1" "apply_before wall_ns=" "apply_after wall_ns=" "apply_rc=0" \
  "creationTimestamp=2026-11-28T10:00:00Z" "event 2026-11-28T10:00:01Z Apply Succeeded" \
  "injected_at=2026-11-28T10:00:01Z" "APPLY: DONE t25-delay-5ms-"
name="$(sed -n 's/^name=//p' <<< "${OUT}")"
if [[ "${name}" =~ ^t25-delay-5ms-[0-9]{8}t[0-9]{6}z$ ]]; then ok "name ${name}"; else bad "name '${name}'"; fi
if diff <(sed -E 's/[0-9]{8}t[0-9]{6}z/<utc>/' "${EVD}/${name}.yaml") "${HERE}/golden-apply-5-30.yaml" > "${TMP}/diff"; then
  ok "manifest equals golden-apply-5-30.yaml"
else
  bad "manifest differs from the golden file"; sed 's/^/    /' "${TMP}/diff"
fi
cmp -s "${EVD}/${name}.yaml" "${NC_SCEN}/created.yaml" && ok "the created file is the evidence manifest" || bad "created file differs"
[[ -s "${EVD}/${name}-apply.txt" ]] && grep -q "APPLY: DONE" "${EVD}/${name}-apply.txt" \
  && ok "apply log written" || bad "no apply log"
grep -q -- '--validate=false' "${NC_LOG}" && bad "kind create used --validate=false" || ok "kind create without --validate=false"
nk="$(grep -vc '^timeout \|^sleep ' "${NC_LOG}")"; nt="$(grep -c '^timeout 20$' "${NC_LOG}")"
[[ "${nk}" -eq "${nt}" ]] && ok "every kubectl call under timeout 20 (${nk})" || bad "kubectl calls ${nk}, timeout 20 lines ${nt}"

# ---------------------------------------------------------------- eks
fresh; put server "${EKS_SERVER}"; run FYP_TARGET=eks -- apply 5 30
expect "apply on EKS" 0 1 "APPLY: DONE"
grep -q '^create --validate=false -f ' "${NC_LOG}" && ok "EKS create --validate=false" || bad "EKS create without --validate=false"

# ---------------------------------------------------------------- read retry
fresh; put list_fail 2; run -- apply 5 30
expect "list fails twice, then apply" 0 1 "read failed (try 1 of 3)" "read failed (try 2 of 3)" "APPLY: DONE"
[[ "$(grep -c '^sleep 10$' "${NC_LOG}")" -eq 2 ]] && ok "read retry: two sleep 10" || bad "read retry: want two sleep 10"
fresh; put list_fail 3; run -- apply 5 30
expect "list fails three times: refused" 1 0 "could not list NetworkChaos objects; nothing applied"

# ---------------------------------------------------------------- apply reset
fresh; put create_mode timeout-exists; run -- apply 5 30
expect "create timed out, object exists" 1 1 "apply_rc=124" "readback=exists" "the fault is live although the call failed" \
  "injected_at=2026-11-28T10:00:01Z" "APPLY: LIVE BUT THE CALL FAILED"
fresh; put create_mode fail-exists; run -- apply 5 30
expect "create failed, object exists" 1 1 "apply_rc=1" "readback=exists" "APPLY: LIVE BUT THE CALL FAILED"
fresh; put create_mode fail-absent; run -- apply 5 30
expect "create failed, object absent" 1 1 "apply_rc=1" "readback=absent" "APPLY: FAILED"
grep -q 'get networkchaos t25-delay-5ms-.* --ignore-not-found -o name' "${NC_LOG}" \
  && ok "the failed create is read back by name" || bad "no readback by name"

# ---------------------------------------------------------------- not injected
fresh; put inject failed; run -- apply 5 30
expect "injection failed" 1 1 "Apply Failed message: Specified qdisc not found" "injected_at=none" "APPLY: NOT INJECTED"

# ---------------------------------------------------------------- delete
fresh; an_object t25-delay-5ms-x patroni-1; put gone_after 3; run -- delete t25-delay-5ms-x
expect "delete, wait, clean qdisc" 0 0 "target=patroni-1" "delete_before wall_ns=" "delete_after wall_ns=" "delete_rc=0" \
  "gone=yes wall_ns=" "qdisc noqueue 0: root refcnt 2" "netem=no" "DELETE: CLEAN"
[[ "$(grep -c '^sleep 2$' "${NC_LOG}")" -eq 2 ]] && ok "delete waited: two sleep 2 before gone" || bad "delete wait: want two sleep 2"
[[ "$(grep -c ' delete networkchaos t25-delay-5ms-x --wait=false' "${NC_LOG}")" -eq 1 ]] && ok "one delete call" || bad "delete calls"
[[ -s "${EVD}/t25-delay-5ms-x-delete.txt" ]] && ok "delete log written" || bad "no delete log"
fresh; an_object t25-delay-5ms-x patroni-1; put qdisc_force "qdisc netem 1: root refcnt 17 limit 1000 delay 5ms"
run -- delete t25-delay-5ms-x
expect "delete with netem left" 1 0 "netem=yes" "DELETE: NOT CLEAN"
fresh; run -- delete t25-delay-5ms-none
expect "delete a name that is not there" 1 0 "no NetworkChaos data/t25-delay-5ms-none"
grep -qE '(^| )delete ' "${NC_LOG}" && bad "delete called for a missing object" || ok "no delete call for a missing object"

# ---------------------------------------------------------------- check, qdisc, kernel-check
fresh; run -- check;                                     expect "check, 0 objects" 0 0 "networkchaos_count=0"
fresh; an_object t25-delay-5ms-x patroni-2; run -- check; expect "check, 1 object" 1 0 "networkchaos_count=1" "data/t25-delay-5ms-x"
fresh; an_object t25-delay-5ms-x patroni-2; run -- qdisc patroni-2
expect "qdisc with a fault" 0 0 "pod patroni-2 node node-patroni-2 container 000000000000 daemon chaos-daemon-x1" "pid1 1013 comm patroni" "qdisc netem 1:" "netem=yes"
fresh; run -- kernel-check node-patroni-0
expect "kernel-check" 0 0 '$ grep sch_netem /proc/modules' '$ cat /proc/sys/kernel/modprobe' '$ nsenter -t 1 -m -- modprobe -n -v sch_netem'
grep -q -- '--field-selector spec.nodeName=node-patroni-0,status.phase=Running' "${NC_LOG}" \
  && [[ "$(grep -c ' exec chaos-daemon-x1 ' "${NC_LOG}")" -eq 1 ]] && ok "kernel-check: one exec on node-patroni-0's daemon" || bad "kernel-check exec"
grep -q 'modprobe sch_netem\|insmod ' <(grep ' exec ' "${NC_LOG}" | sed 's/modprobe -n -v sch_netem//') \
  && bad "kernel-check script loads a module" || ok "kernel-check script has no load (only modprobe -n)"

if [[ "${fail}" -eq 0 ]]; then echo "NETCHAOS TESTS: ALL PASS"; else echo "NETCHAOS TESTS: FAIL"; fi
exit "${fail}"
