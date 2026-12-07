#!/usr/bin/env bash
# Offline tests of tunnel-up.sh, tunnel-down.sh and demo-key.sh (demo console
# plan 10.2, package A1), and of check-eks-values.sh's Traefik part. No
# cluster, no AWS, no Cloudflare: kubectl, helm, kind and aws are the fakes in
# fake-bin/, which log every call to calls.log and act on state files. HOME is
# a scratch folder in every case, so the real ~/.fyp-tunnel-token,
# ~/.fyp-demo-key and ~/.kube are never read.
#
#   A. tunnel-up.sh, the other-cluster check (both targets): reachable with a
#      tunnel Deployment -> refuse; reachable without -> proceed; unreachable
#      without --other-unreachable-ok -> refuse; with it -> proceed; a missing
#      EKS kubeconfig counts as unreachable; a hung cluster is given up on
#      within the 10 s limit. Every refusal: exit 1, one ERROR line naming
#      the other cluster, no Secret applied, no helm install.
#   B. tunnel-up.sh, the happy paths: kind uses values-local.yaml and plain
#      apply, never aws; eks runs lab_guard, uses values-eks.yaml,
#      --disable-openapi-validation and server-side apply; both Secrets carry
#      the files' content (whitespace dropped), under the keys token and key.
#   C. tunnel-up.sh refusals before any change: token or key file missing,
#      empty, mode 644, wrong shape; namespace missing; release deployed or
#      failed; rollout failure; no registered connection.
#   D. Secrecy: the token and the key never appear in any output or in any
#      logged command line.
#   E. tunnel-down.sh: uninstalls a deployed release with --wait, deletes both
#      Secrets, never touches the token files or the other cluster; absent
#      release: nothing uninstalled; eks: lab_guard and the EKS kubeconfig.
#   F. demo-key.sh: format, mode 600, printed once, a new key each run, usage.
#   G. Usage errors of the two tunnel scripts.
#   H. check-eks-values.sh, Traefik part, on a scratch copy: the real files
#      pass; a different digest, a different versionOverride, a hostPort, a
#      LoadBalancer Service, the instruments node, or a different chart pin in
#      bootstrap-eks.sh each fail it. The chart render puts the token only in
#      a secretKeyRef.
#
# Exit: 0 all pass; 1 a case failed. Usage: infra/scripts/tests/tunnel/run.sh [-v]
#
# The checks are handed to `eval` in single quotes on purpose, so they expand
# when they run: SC2016 (no expansion in single quotes), SC2034 (variables read
# only inside those strings) and SC2317 (helpers called only from them) are off.
# shellcheck disable=SC2016,SC2034,SC2317
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
REPO="$(cd "${SCRIPTS}/../.." && pwd)"
VERBOSE=0; [[ "${1:-}" == -v ]] && VERBOSE=1
REAL_HELM="$(command -v helm || true)"
TMP="$(mktemp -d)"; trap 'rm -rf "${TMP}"' EXIT
fail=0
ok()  { echo "PASS $*"; }
bad() { echo "FAIL $*"; fail=1; }

TOKEN="eyJhIjoiRkFLRVRPS0VOTUFSS0VSMDAwMDAwMDAwMDAwMDAwMDAwMDAwMCIsInQiOiJ0ZXN0In0="
KEY="abcd-ef23-ghjk"
FAKE_ACCOUNT="$(jq -r .lab_account_id "${REPO}/infra/terraform/env/lab.tfvars.json")"
export FAKE_ACCOUNT

# new_case <name>: fresh FAKE_DIR (state/, calls.log) and HOME with both files
# (mode 600) and ~/.kube/fyp-eks. Sets C (the case folder).
new_case() {
  C="${TMP}/$1"
  mkdir -p "${C}/state" "${C}/home/.kube"
  : > "${C}/calls.log"
  printf '%s\n' "${TOKEN}" > "${C}/home/.fyp-tunnel-token"
  printf '%s\n' "${KEY}" > "${C}/home/.fyp-demo-key"
  chmod 600 "${C}/home/.fyp-tunnel-token" "${C}/home/.fyp-demo-key"
  printf 'apiVersion: v1\nkind: Config\n# fake eks kubeconfig\n' > "${C}/home/.kube/fyp-eks"
}
state() { : > "${C}/state/$1"; }
# run_script <script> <args...>: runs it with the fakes; sets RC, OUT (stdout
# and stderr together in ${C}/out.txt) and SECS (wall time).
run_script() {
  local s="$1" t0 t1; shift
  t0="$(date +%s.%N)"
  env PATH="${HERE}/fake-bin:${PATH}" HOME="${C}/home" FAKE_DIR="${C}" TUNNEL_REGISTER_WAIT_S=2 \
    "${SCRIPTS}/${s}" "$@" > "${C}/out.txt" 2>&1
  RC=$?
  t1="$(date +%s.%N)"
  SECS="$(python3 -I -c 'import sys; print(f"{float(sys.argv[2]) - float(sys.argv[1]):.1f}")' "${t0}" "${t1}")"
  if [[ "${VERBOSE}" -eq 1 ]]; then echo "--- ${C##*/} (rc ${RC}, ${SECS} s)"; cat "${C}/out.txt"; echo "--- calls"; cat "${C}/calls.log"; fi
}
out_has()    { grep -qF -- "$1" "${C}/out.txt"; }
calls_has()  { grep -qE -- "$1" "${C}/calls.log"; }
calls_n()    { grep -cE -- "$1" "${C}/calls.log"; }
error_lines() { grep -c '^ERROR: ' "${C}/out.txt"; }
# expect <label> <condition...>: PASS when the command succeeds.
expect() { local l="$1"; shift; if "$@"; then ok "${l}"; else bad "${l}"; fi; }
nothing_changed() { ! calls_has ' apply | install ' && ! ls "${C}"/applied-* > /dev/null 2>&1; }
no_aws() { ! calls_has '^aws '; }
secret_clean() { ! grep -qF -- "${TOKEN}" "${C}/out.txt" "${C}/calls.log" && ! grep -qF -- "${KEY}" "${C}/out.txt" "${C}/calls.log"; }

# refused <label> <other>: the refusal shape shared by the A and C cases.
refused() {
  local l="$1" other="$2"
  if [[ "${RC}" -eq 1 && "$(error_lines)" -eq 1 ]] && nothing_changed && secret_clean \
     && { [[ -z "${other}" ]] || grep -q "^ERROR: .*${other}" "${C}/out.txt"; }; then
    ok "${l}: exit 1, one ERROR line${other:+ naming ${other}}, no apply or install, no secret printed"
  else
    bad "${l}: rc ${RC}, ERROR lines $(error_lines), see ${C}/out.txt"; [[ "${VERBOSE}" -eq 1 ]] || cat "${C}/out.txt"
  fi
}
proceeded() { # label values-file
  if [[ "${RC}" -eq 0 ]] && calls_has "^helm .* install tunnel .*/infra/charts/tunnel -n ingress -f .*/infra/charts/tunnel/$2" \
     && out_has "TUNNEL: UP" && secret_clean; then
    ok "$1: exit 0, helm install with $2, TUNNEL: UP"
  else
    bad "$1: rc ${RC}"; [[ "${VERBOSE}" -eq 1 ]] || cat "${C}/out.txt"
  fi
}

echo "== A. the other-cluster check"
new_case a1; state eks.tunnel
run_script tunnel-up.sh kind
refused "A1 kind, eks reachable with a tunnel" "eks cluster has a tunnel Deployment"
new_case a2
run_script tunnel-up.sh kind
proceeded "A2 kind, eks reachable without a tunnel" values-local.yaml
expect "A2 output says eks reachable, no tunnel" out_has "eks cluster: reachable, no tunnel Deployment"
new_case a3; state eks.unreach
run_script tunnel-up.sh kind
refused "A3 kind, eks unreachable, no flag" "eks cluster unreachable"
expect "A3 the refusal names the flag" out_has "rerun with --other-unreachable-ok"
new_case a4; state eks.unreach
run_script tunnel-up.sh kind --other-unreachable-ok
proceeded "A4 kind, eks unreachable, --other-unreachable-ok" values-local.yaml
expect "A4 warning printed" out_has "WARNING: eks cluster unreachable"
new_case a5; rm -f "${C}/home/.kube/fyp-eks"
run_script tunnel-up.sh kind
refused "A5 kind, no ~/.kube/fyp-eks, no flag" "eks cluster unreachable: kubeconfig .* not found"
expect "A5 no kubectl call to eks" eval '! calls_has "^kubectl eks "'
new_case a6; rm -f "${C}/home/.kube/fyp-eks"
run_script tunnel-up.sh --other-unreachable-ok kind
proceeded "A6 kind, no ~/.kube/fyp-eks, flag first" values-local.yaml
new_case a7; state eks.hang
run_script tunnel-up.sh kind
refused "A7 kind, eks hangs" "eks cluster unreachable: no answer within 10 s"
expect "A7 given up on in under 15 s (${SECS} s)" python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) < 15 else 1)' "${SECS}"
expect "A7 the check used --request-timeout=10s" calls_has '^kubectl eks --request-timeout=10s -n ingress get deployment tunnel'
new_case a8; state kind.tunnel
run_script tunnel-up.sh eks
refused "A8 eks, kind reachable with a tunnel" "kind cluster has a tunnel Deployment"
new_case a9
run_script tunnel-up.sh eks
proceeded "A9 eks, kind reachable without a tunnel" values-eks.yaml
new_case a10; state kind.unreach
run_script tunnel-up.sh eks
refused "A10 eks, kind unreachable (kind get kubeconfig fails), no flag" "kind cluster unreachable"
new_case a11; state kind.unreach
run_script tunnel-up.sh eks --other-unreachable-ok
proceeded "A11 eks, kind unreachable, --other-unreachable-ok" values-eks.yaml
C="${TMP}/a9"
expect "A12 eks target: kind asked through kind's kubeconfig with the 10 s limit" calls_has '^kubectl kind --request-timeout=10s -n ingress get deployment tunnel'
expect "A12 eks target: the eks cluster never asked for the other check" eval '! calls_has "^kubectl eks --request-timeout"'

echo "== B. happy paths"
C="${TMP}/a2"
expect "B1 kind: no aws call" no_aws
expect "B1 kind: no --disable-openapi-validation" eval '! calls_has "disable-openapi-validation"'
expect "B1 kind: Secrets through plain apply on kind" calls_has '^kubectl kind apply -f .*/tunnel-token.yaml'
expect "B1 kind: tunnel-token holds the token under key token" grep -qF "  token: $(printf '%s' "${TOKEN}" | base64 -w0)" "${C}/applied-kind-tunnel-token.yaml"
expect "B1 kind: demo-key in experiment under key key" grep -qF "  key: $(printf '%s' "${KEY}" | base64 -w0)" "${C}/applied-kind-demo-key.yaml"
expect "B1 kind: demo-key namespace experiment" grep -q '^  namespace: experiment$' "${C}/applied-kind-demo-key.yaml"
expect "B1 kind: tunnel-token namespace ingress" grep -q '^  namespace: ingress$' "${C}/applied-kind-tunnel-token.yaml"
expect "B1 kind: registered count printed" out_has "cloudflared: 2 registered connection(s)"
expect "B1 kind: install after both applies" python3 -I -c '
import sys
lines = open(sys.argv[1]).read().splitlines()
a = [i for i, l in enumerate(lines) if " apply " in l]
h = [i for i, l in enumerate(lines) if " install tunnel " in l]
sys.exit(0 if len(a) == 2 and len(h) == 1 and max(a) < h[0] else 1)' "${C}/calls.log"
C="${TMP}/a9"
expect "B2 eks: lab_guard made its two aws calls" eval '[[ "$(calls_n "^aws ")" -eq 2 ]]'
expect "B2 eks: --disable-openapi-validation" calls_has '^helm eks install tunnel .*--disable-openapi-validation'
expect "B2 eks: server-side apply with --validate=false" calls_has '^kubectl eks apply --server-side .*--validate=false'
expect "B2 eks: tunnel-token holds the token" grep -qF "  token: $(printf '%s' "${TOKEN}" | base64 -w0)" "${C}/applied-eks-tunnel-token.yaml"
expect "B2 eks: API server checked (*.eks.amazonaws.com)" out_has "API server https://6CEC"

echo "== C. refusals before any change"
new_case c1; rm -f "${C}/home/.fyp-tunnel-token"
run_script tunnel-up.sh kind
refused "C1 token file missing" "tunnel token file"
expect "C1 no kubectl or helm call" eval '! calls_has "^(kubectl|helm) "'
new_case c2; : > "${C}/home/.fyp-tunnel-token"
run_script tunnel-up.sh kind
refused "C2 token file empty" "is empty"
new_case c3; chmod 644 "${C}/home/.fyp-tunnel-token"
run_script tunnel-up.sh kind
refused "C3 token file mode 644" "has mode 644; run chmod 600"
new_case c4; printf 'not a token %s\n' "${KEY}" > "${C}/home/.fyp-tunnel-token"
run_script tunnel-up.sh kind
refused "C4 token file wrong shape" "does not look like a tunnel token"
new_case c5; rm -f "${C}/home/.fyp-demo-key"
run_script tunnel-up.sh kind
refused "C5 demo key file missing" "demo-key.sh new"
new_case c6; printf 'short\n' > "${C}/home/.fyp-demo-key"
run_script tunnel-up.sh kind
refused "C6 demo key wrong shape" "not in the demo-key.sh format"
new_case c7; chmod 640 "${C}/home/.fyp-demo-key"
run_script tunnel-up.sh kind
refused "C7 demo key mode 640" "has mode 640"
new_case c8; state kind.nons-ingress
run_script tunnel-up.sh kind
refused "C8 namespace ingress missing" "namespace ingress not found"
new_case c9; state kind.nons-experiment
run_script tunnel-up.sh kind
refused "C9 namespace experiment missing" "namespace experiment not found"
new_case c10; echo deployed > "${C}/state/kind.release"
run_script tunnel-up.sh kind
refused "C10 release already deployed" "tunnel-down.sh kind first"
new_case c11; echo failed > "${C}/state/kind.release"
run_script tunnel-up.sh kind
refused "C11 release failed" "'failed'"
new_case c12; state kind.absent
run_script tunnel-up.sh kind
refused "C12 no kind cluster" "kind cluster fyp not found"
new_case c13; state kind.rollout-fail
run_script tunnel-up.sh kind
expect "C13 rollout failure: exit 1 with the tunnel-down hint" eval '[[ ${RC} -eq 1 ]] && out_has "tunnel-down.sh kind" && secret_clean'
new_case c14; state kind.noreg
run_script tunnel-up.sh kind
expect "C14 no registered connection: exit 1 after the wait" eval '[[ ${RC} -eq 1 ]] && out_has "no registered connection in 2 s" && secret_clean'

echo "== D. secrecy over every case so far"
leak=0
for d in "${TMP}"/*/; do
  if grep -rqF -e "${TOKEN}" -e "${KEY}" "${d}out.txt" "${d}calls.log" 2>/dev/null; then leak=1; echo "  leak in ${d}"; fi
done
expect "D1 no token or key in any output or logged command line" eval '[[ ${leak} -eq 0 ]]'

echo "== E. tunnel-down.sh"
new_case e1; echo deployed > "${C}/state/kind.release"; rm -f "${C}/home/.fyp-tunnel-token" "${C}/home/.fyp-demo-key"
run_script tunnel-down.sh kind
expect "E1 kind deployed: exit 0, TUNNEL: DOWN" eval '[[ ${RC} -eq 0 ]] && out_has "TUNNEL: DOWN on kind."'
expect "E1 helm uninstall --wait" calls_has '^helm kind uninstall tunnel -n ingress --wait'
expect "E1 both Secrets deleted" eval 'calls_has "^kubectl kind -n ingress delete secret tunnel-token --ignore-not-found" && calls_has "^kubectl kind -n experiment delete secret demo-key --ignore-not-found"'
expect "E1 no aws, no eks call, works without the token files" eval 'no_aws && ! calls_has "^(kubectl|helm) eks "'
new_case e2
run_script tunnel-down.sh kind
expect "E2 kind absent: exit 0, no uninstall, Secrets still deleted" eval '[[ ${RC} -eq 0 ]] && ! calls_has " uninstall " && calls_has "delete secret tunnel-token"'
new_case e3; echo deployed > "${C}/state/eks.release"
run_script tunnel-down.sh eks
expect "E3 eks: lab_guard, uninstall on eks, no kind call" eval '[[ ${RC} -eq 0 ]] && [[ "$(calls_n "^aws ")" -eq 2 ]] && calls_has "^helm eks uninstall tunnel" && ! calls_has "^kind "'
new_case e4; state kind.absent
run_script tunnel-down.sh kind
expect "E4 no kind cluster: exit 1, nothing deleted" eval '[[ ${RC} -eq 1 ]] && ! calls_has "delete|uninstall"'

echo "== F. demo-key.sh"
new_case f1; rm -f "${C}/home/.fyp-demo-key"
run_script demo-key.sh new
k1="$(cat "${C}/home/.fyp-demo-key" 2>/dev/null)"
expect "F1 exit 0, file written" eval '[[ ${RC} -eq 0 && -n "${k1}" ]]'
expect "F1 format xxxx-xxxx-xxxx, no look-alikes" eval '[[ "${k1}" =~ ^[a-hj-km-np-z2-9]{4}-[a-hj-km-np-z2-9]{4}-[a-hj-km-np-z2-9]{4}$ ]]'
expect "F1 mode 600" eval '[[ "$(stat -c %a "${C}/home/.fyp-demo-key")" == 600 ]]'
expect "F1 printed exactly once" eval '[[ "$(grep -cF -- "${k1}" "${C}/out.txt")" -eq 1 ]]'
expect "F1 no temporary file left" eval '[[ "$(find "${C}/home" -maxdepth 1 -name ".fyp-demo-key.*" | wc -l)" -eq 0 ]]'
chmod 644 "${C}/home/.fyp-demo-key"
run_script demo-key.sh new
k2="$(cat "${C}/home/.fyp-demo-key")"
expect "F2 second run: a new key, mode back to 600" eval '[[ ${RC} -eq 0 && "${k2}" != "${k1}" && "$(stat -c %a "${C}/home/.fyp-demo-key")" == 600 ]]'
expect "F2 tunnel-up.sh accepts its format" eval 'printf "%s" "${k2}" | grep -qE "^[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}$"'
run_script demo-key.sh
expect "F3 no argument: exit 2, key unchanged" eval '[[ ${RC} -eq 2 && "$(cat "${C}/home/.fyp-demo-key")" == "${k2}" ]]'
run_script demo-key.sh old
expect "F4 wrong argument: exit 2" eval '[[ ${RC} -eq 2 ]]'

echo "== G. usage"
new_case g1
for args in "" "aws" "kind eks" "kind --force"; do
  # shellcheck disable=SC2086
  run_script tunnel-up.sh ${args}
  expect "G tunnel-up.sh '${args}': exit 2, nothing called" eval '[[ ${RC} -eq 2 ]] && [[ ! -s "${C}/calls.log" ]]'
done
for args in "" "aws" "kind eks" "kind --other-unreachable-ok"; do
  # shellcheck disable=SC2086
  run_script tunnel-down.sh ${args}
  expect "G tunnel-down.sh '${args}': exit 2, nothing called" eval '[[ ${RC} -eq 2 ]] && [[ ! -s "${C}/calls.log" ]]'
done

echo "== H. check-eks-values.sh, Traefik part (scratch copy)"
if [[ -z "${REAL_HELM}" ]] || ! python3 -I -c 'import yaml' 2>/dev/null; then
  bad "H needs helm and PyYAML"
else
  R="${TMP}/repo"
  mkdir -p "${R}/infra/scripts"
  cp -r "${REPO}/infra/charts" "${REPO}/infra/ingress" "${R}/infra/"
  cp "${SCRIPTS}/check-eks-values.sh" "${SCRIPTS}/bootstrap-local.sh" "${SCRIPTS}/bootstrap-eks.sh" "${R}/infra/scripts/"
  cp -r "${R}/infra/ingress" "${TMP}/ingress.orig"
  cp "${R}/infra/scripts/bootstrap-eks.sh" "${TMP}/bootstrap-eks.orig"
  cve() { "${R}/infra/scripts/check-eks-values.sh" > "${TMP}/cve.txt" 2>&1; echo $?; }
  restore() { rm -rf "${R}/infra/ingress"; cp -r "${TMP}/ingress.orig" "${R}/infra/ingress"; cp "${TMP}/bootstrap-eks.orig" "${R}/infra/scripts/bootstrap-eks.sh"; }
  E="${R}/infra/ingress/traefik-values-eks.yaml"
  rc="$(cve)"
  expect "H1 the real files: exit 0, CHECK-EKS-VALUES: PASS, tunnel chart listed" eval '[[ ${rc} -eq 0 ]] && grep -q "^CHECK-EKS-VALUES: PASS" "${TMP}/cve.txt" && grep -q "^== tunnel (release tunnel, namespace ingress, role workload)" "${TMP}/cve.txt"'
  # mutate <label> <check-line> <python edit of the text>
  mutate() {
    local l="$1" want="$2" file="$3" edit="$4" rc
    restore
    python3 -I -c "import sys; p = sys.argv[1]; s = open(p).read(); s2 = ${edit}; assert s2 != s, 'no change'; open(p, 'w').write(s2)" "${file}" \
      || { bad "${l}: the edit did not apply"; return; }
    rc="$(cve)"
    if [[ "${rc}" -eq 1 ]] && grep -q "^${want}: FAIL" "${TMP}/cve.txt" && grep -q '^CHECK-EKS-VALUES: FAIL' "${TMP}/cve.txt"; then
      ok "${l}: exit 1, ${want}: FAIL"
    else
      bad "${l}: rc ${rc}"; grep -E '^(IMAGE|VERSION|CHART|HOST|SERVICE|PLACEMENT|CONTROL)' "${TMP}/cve.txt"
    fi
  }
  mutate "H2 other digest in the EKS layer" IMAGE "${E}" "s.replace('sha256:f4bb', 'sha256:0000', 1)"
  mutate "H3 other versionOverride" VERSION-OVERRIDE "${E}" "s.replace('versionOverride: v3.7.17', 'versionOverride: v3.7.16')"
  mutate "H4 a hostPort in the EKS layer" HOST-PORT "${E}" "s + 'ports:\n  web:\n    hostPort: 8088\n'"
  mutate "H5 LoadBalancer Service" SERVICE "${E}" "s.replace('type: ClusterIP', 'type: LoadBalancer')"
  mutate "H6 instruments node" PLACEMENT "${E}" "s.replace('fyp.io/role: workload', 'fyp.io/role: instruments')"
  mutate "H7 kind placement string in the EKS layer" CONTROL-PLANE "${E}" "s + '# node-role.kubernetes.io/control-plane\n'"
  mutate "H8 other chart pin in bootstrap-eks.sh" CHART-PIN "${R}/infra/scripts/bootstrap-eks.sh" "s.replace('traefik@sha256:89dc', 'traefik@sha256:0000')"
  mutate "H9 no tolerations in the EKS layer" PLACEMENT "${E}" "s[:s.index('tolerations:')]"
  restore
  render="$("${REAL_HELM}" template tunnel "${REPO}/infra/charts/tunnel" -n ingress -f "${REPO}/infra/charts/tunnel/values-eks.yaml")"
  expect "H10 tunnel render: TUNNEL_TOKEN only from secretKeyRef tunnel-token/token" python3 -I -c '
import sys, yaml
d = [x for x in yaml.safe_load_all(sys.stdin) if x and x.get("kind") == "Deployment"][0]
c = d["spec"]["template"]["spec"]["containers"][0]
env = {e["name"]: e for e in c.get("env", [])}
ok = list(env) == ["TUNNEL_TOKEN"] and "value" not in env["TUNNEL_TOKEN"] \
     and env["TUNNEL_TOKEN"]["valueFrom"]["secretKeyRef"] == {"name": "tunnel-token", "key": "token"} \
     and not any("token" in a for a in c["args"])
sys.exit(0 if ok else 1)' <<< "${render}"
fi

echo
if [[ "${fail}" -eq 0 ]]; then echo "TUNNEL TESTS: PASS"; else echo "TUNNEL TESTS: FAIL"; fi
exit "${fail}"
