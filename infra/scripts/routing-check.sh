#!/usr/bin/env bash
# Checks the db-routing layer (D105, D107) from inside the cluster: psql runs
# in a Patroni pod (container `patroni`) and connects through the HAProxy and
# PgBouncer Services, exactly as an application pod would.
#
#   write              one connection to HAProxy :5000 as the superuser:
#                      the pod that answered and pg_is_in_recovery()
#   read               ten separate connections to HAProxy :5001
#   watch [SECONDS]    the write query once a second (default 300 s, or until
#                      Ctrl-C): timestamp, attempt duration in ms, pod and
#                      recovery flag, or the error
#   pgbouncer          SHOW CONFIG, SHOW DATABASES and SHOW POOLS on PgBouncer's admin
#                      console as pgbouncer_stats, then one login attempt as
#                      wallet_writer on wallet_rw, showing the error text
#   stats              HAProxy's server table for both Patroni backends
#   steady [SECONDS]   steady-state check (default 600 s): HAProxy stats at
#                      the start and the end of an idle window. PASS when, for
#                      every Patroni server, lastchg >= SECONDS at the end and
#                      chkdown, status and wretr (hidden connect retries,
#                      D137, D146, D184) are unchanged, with no MAINT state,
#                      on the same HAProxy pod. Failed checks that did not
#                      reach `fall` (chkfail) are reported, not failed.
#                      HAProxy's log lines from the window are printed as
#                      supporting evidence. One exception: the stats CSV has
#                      no server address (HAProxy fills `addr` only with
#                      `stats show-legends`), so a DNS change (new IP or a
#                      resolution failure) is detected from the log and also
#                      fails the check.
#   steady-finish FILE   the end of a `steady` check whose process stopped
#                      before its window ended (brief P5-S2 Section 8
#                      correction 14). FILE is that check's output: the HAProxy
#                      pod, window start and start tables are read from it. The
#                      end is read now, on the same HAProxy pod (by name), with
#                      the same rules, except that lastchg must be at least the
#                      time since the window start (now later than the planned
#                      end), so no state change since the start can hide. chkdown
#                      and wretr are counters, so "unchanged now" also covers
#                      the window. The log lines are read from the window start.
#
# Pod IPs are printed with the pod name, from `kubectl get pods`.
#
# Passwords are read from the Secrets and piped into the pod on standard
# input, where they live only in a mode-0600 pgpass file that is removed on
# exit. No password is ever a command argument, a local file or printed.
#
# Kubeconfig (brief rule 2): uses KUBECONFIG if it is set, otherwise a private
# kubeconfig for kind cluster `fyp`, so it never touches another context.
#
# Usage (from anywhere):
#   infra/scripts/routing-check.sh write|read|watch|pgbouncer|stats|steady [SECONDS]
#   infra/scripts/routing-check.sh steady-finish FILE
set -euo pipefail

CLUSTER="fyp"
NS="data"
HAPROXY_HOST="haproxy.${NS}.svc.cluster.local"
PGBOUNCER_HOST="pgbouncer.${NS}.svc.cluster.local"
QUERY="SELECT inet_server_addr(), pg_is_in_recovery()"
# Patroni server rows in HAProxy's stats.
BACKENDS="patroni_primary patroni_replicas"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { die "usage: $0 write|read|watch [SECONDS]|pgbouncer|stats|steady [SECONDS]|steady-finish FILE"; }

MODE="${1:-}"
SECONDS_ARG="${2:-}"
case "${MODE}" in
  write|read|pgbouncer|stats) ;;
  watch)  SECONDS_ARG="${SECONDS_ARG:-300}" ;;
  steady) SECONDS_ARG="${SECONDS_ARG:-600}" ;;
  steady-finish) FINISH_FILE="${SECONDS_ARG}"; SECONDS_ARG=""
                 [[ -f "${FINISH_FILE}" ]] || die "steady-finish: no file '${FINISH_FILE}'" ;;
  *) usage ;;
esac
if [[ -n "${SECONDS_ARG}" && ! "${SECONDS_ARG}" =~ ^[1-9][0-9]*$ ]]; then
  die "SECONDS must be a positive whole number, got '${SECONDS_ARG}'"
fi

for tool in kubectl awk base64; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done

# ---------------------------------------------------------------- kubeconfig
WORK="$(umask 077 && mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
if [[ -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
echo "Kubernetes context: $(kubectl config current-context)" >&2

# ---------------------------------------------------------------- helpers
# "name ip" for every pod in the namespace, for the IP-to-name mapping.
pod_map() {
  kubectl -n "${NS}" get pods \
    -o go-template='{{range .items}}{{.metadata.name}} {{.status.podIP}}{{"\n"}}{{end}}' \
    > "${WORK}/pods"
}

# The Patroni pod psql runs in: PSQL_POD if set, else the first Running one.
runner_pod() {
  if [[ -n "${PSQL_POD:-}" ]]; then echo "${PSQL_POD}"; return; fi
  kubectl -n "${NS}" get pods -l app.kubernetes.io/name=patroni \
    --field-selector=status.phase=Running \
    -o go-template='{{range .items}}{{.metadata.name}}{{"\n"}}{{end}}' | awk 'NR == 1'  # not head: an early exit would SIGPIPE kubectl under pipefail
}

# pgpass lines on stdout, straight from the Secrets. Never stored locally.
superuser_pgpass() {
  kubectl -n "${NS}" get secret patroni-credentials \
    -o go-template='{{index .data "superuser-password"}}' | base64 -d \
    | awk '{print "*:*:*:postgres:" $0}'
}
userlist_pgpass() {
  # userlist.txt lines are "user" "password".
  kubectl -n "${NS}" get secret pgbouncer-auth \
    -o go-template='{{index .data "userlist.txt"}}' | base64 -d \
    | awk -F'"' 'NF >= 5 {print "*:*:*:" $2 ":" $4}'
}

# Runs a shell snippet in the runner pod with the pgpass lines from stdin in
# $PGPASSFILE. The snippet text holds no secret.
in_pod() { # snippet [args for the snippet]
  local pod; pod="$(runner_pod)"
  [[ -n "${pod}" ]] || die "no Running Patroni pod in namespace ${NS}"
  echo "psql runs in pod ${pod} (container patroni)" >&2
  # shellcheck disable=SC2016  # expanded inside the pod, not here
  local prelude='set -u
umask 077
PGPASSFILE="$(mktemp)"; export PGPASSFILE
trap '\''rm -f "$PGPASSFILE"'\'' EXIT
trap '\''exit 130'\'' INT TERM HUP PIPE
cat > "$PGPASSFILE"
export PGCONNECT_TIMEOUT=2
'
  kubectl -n "${NS}" exec -i "${pod}" -c patroni -- sh -c "${prelude}$1" sh "${@:2}"
}

# Replaces "ip|flag" with "pod (ip)  in_recovery=flag" in each line.
name_ips() {
  awk -v map="${WORK}/pods" '
    BEGIN { while ((getline line < map) > 0) { split(line, f, " "); name[f[2]] = f[1] } }
    {
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^[0-9.]+\|[tf]$/) {
          split($i, p, "|")
          n = (p[1] in name) ? name[p[1]] : "unknown-pod"
          $i = sprintf("%-10s (%s)  in_recovery=%s", n, p[1], p[2])
        }
      }
      print; fflush()
    }'
}

# shellcheck disable=SC2016  # $1 and $2 expand inside the pod
PSQL_ONE='psql -X -A -t -q -v ON_ERROR_STOP=1 -U postgres -d postgres -h '"${HAPROXY_HOST}"' -p "$1" -c "$2" 2>&1 | tr "\n" " "; echo'

# HAProxy's stats CSV, through the API server's pod proxy.
haproxy_pod() {
  kubectl -n "${NS}" get pods -l app.kubernetes.io/name=haproxy \
    --field-selector=status.phase=Running \
    -o go-template='{{range .items}}{{.metadata.name}} {{.metadata.uid}}{{"\n"}}{{end}}' | awk 'NR == 1'  # not head: an early exit would SIGPIPE kubectl under pipefail
}
stats_table() { # pod outfile -> "pxname svname status chkfail chkdown lastchg check_status"; raw CSV in outfile.csv
  kubectl get --raw "/api/v1/namespaces/${NS}/pods/$1:8404/proxy/stats;csv;norefresh" \
    | tee "$2.csv" \
    | awk -F, -v want="${BACKENDS}" '
        NR == 1 { sub(/^# /, ""); for (i = 1; i <= NF; i++) col[$i] = i; next }
        index(" " want " ", " " $col["pxname"] " ") && $col["svname"] != "FRONTEND" && $col["svname"] != "BACKEND" {
          st = $col["status"]; gsub(/ /, "_", st)
          print $col["pxname"], $col["svname"], st, $col["chkfail"]+0, $col["chkdown"]+0, $col["lastchg"]+0, $col["check_status"]
        }' > "$2"
  [[ -s "$2" ]] || die "no Patroni server rows in HAProxy stats from pod $1"
}
print_table() {
  { echo "BACKEND SERVER STATUS CHKFAIL CHKDOWN LASTCHG_S CHECK"; cat "$1"; } | column -t
}
# steady only: "pxname svname wretr" for the Patroni servers, from the CSV that
# stats_table saved, so start and end each come from one stats read.
wretr_table() { # csvfile outfile
  awk -F, -v want="${BACKENDS}" '
    NR == 1 { sub(/^# /, ""); for (i = 1; i <= NF; i++) col[$i] = i; if (!("wretr" in col)) exit 3; next }
    index(" " want " ", " " $col["pxname"] " ") && $col["svname"] != "FRONTEND" && $col["svname"] != "BACKEND" {
      print $col["pxname"], $col["svname"], $col["wretr"]+0
    }' "$1" > "$2" || die "no wretr column in HAProxy stats ($1)"
  [[ -s "$2" ]] || die "no Patroni server rows with wretr in $1"
}

# steady and steady-finish: the end read, the verdict per server and the log.
# lastchg must be >= WIN seconds (the window, or the time since its start).
steady_end() { # haproxy-pod start-utc win
  local hp="$1" start="$2" win="$3" end verdict dns
  end="$(date -u +%FT%TZ)"
  stats_table "${hp}" "${WORK}/end"
  wretr_table "${WORK}/end.csv" "${WORK}/end.wretr"
  echo "-- end ${end}"; print_table "${WORK}/end"
  echo "-- end wretr"; column -t "${WORK}/end.wretr"

  echo "-- verdict per server"
  set +e
  # wretr is a counter since HAProxy started, so it is compared between the two
  # ends of this window, on the same pod (brief Section 6, mistake 10).
  awk -v win="${win}" -v ws="${WORK}/start.wretr" -v we="${WORK}/end.wretr" '
    BEGIN {
      while ((getline l < ws) > 0) { split(l, f, " "); w0[f[1] " " f[2]] = f[3] }
      while ((getline l < we) > 0) { split(l, f, " "); w1[f[1] " " f[2]] = f[3] }
    }
    NR == FNR { s[$1 " " $2] = $0; next }
    {
      key = $1 " " $2
      if (!(key in s)) { printf "%-34s FAIL (missing at start)\n", key; bad++; next }
      split(s[key], a, " ")
      why = ""
      if ($6 < win)               why = why sprintf(" lastchg=%s<%s", $6, win)
      if ($5 != a[5])             why = why sprintf(" chkdown %s->%s", a[5], $5)
      if ($3 != a[3])             why = why sprintf(" status %s->%s", a[3], $3)
      if ($3 ~ /MAINT/ || a[3] ~ /MAINT/) why = why " MAINT"
      if (!(key in w0) || !(key in w1)) why = why " wretr missing"
      else if (w1[key] != w0[key]) why = why sprintf(" wretr %s->%s", w0[key], w1[key])
      note = ($4 != a[4]) ? sprintf("  (note: %d failed check(s) below fall, chkfail %s->%s)", $4 - a[4], a[4], $4) : ""
      if (why == "") printf "%-34s ok   %s lastchg=%ss chkdown=%s wretr=%s%s\n", key, $3, $6, $5, w1[key], note
      else         { printf "%-34s FAIL%s%s\n", key, why, note; bad++ }
    }
    END { exit (bad > 0) }' "${WORK}/start" "${WORK}/end"
  verdict=$?
  set -e

  echo "-- HAProxy log lines since ${start} (unprefixed stream; supporting evidence)"
  kubectl -n "${NS}" logs "${hp}" --since-time="${start}" --timestamps \
    | awk '{ line = $0; sub(/^[^ ]+ /, "", line) } line !~ /^\[/' > "${WORK}/log"
  if [[ -s "${WORK}/log" ]]; then cat "${WORK}/log"; else echo "(none)"; fi
  echo "log lines: $(wc -l < "${WORK}/log")"
  # DNS changes are visible only in the log (see the header).
  dns="$(grep -c -i -E 'changed its IP|resolution|DNS|maintenance' "${WORK}/log" || true)"
  echo "DNS or maintenance log lines: ${dns}"
  [[ "${dns}" -eq 0 ]] || verdict=1

  if [[ "${verdict}" -eq 0 ]]; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
}

# ---------------------------------------------------------------- modes
case "${MODE}" in
write)
  pod_map
  echo "write: ${HAPROXY_HOST}:5000 as postgres: ${QUERY}"
  superuser_pgpass | in_pod "${PSQL_ONE}" 5000 "${QUERY}" | name_ips
  ;;

read)
  pod_map
  echo "read: 10 separate connections to ${HAPROXY_HOST}:5001 as postgres"
  # shellcheck disable=SC2016
  superuser_pgpass | in_pod 'i=1; while [ "$i" -le 10 ]; do printf "%2d  " "$i"; '"${PSQL_ONE}"'; i=$((i + 1)); done' 5001 "${QUERY}" \
    | name_ips | tee "${WORK}/read.out"
  echo "per pod:"
  awk '{for (i = 1; i <= NF; i++) if ($i ~ /^in_recovery=/) print "  " $2, $i}' "${WORK}/read.out" | sort | uniq -c
  ;;

watch)
  pod_map
  echo "watch: ${HAPROXY_HOST}:5000 once a second for ${SECONDS_ARG} s (Ctrl-C stops). Times are UTC, from the pod."
  echo "columns: attempt start, attempt duration (connect + query), result"
  # The loop runs inside the pod and ends on its own after SECONDS, so it
  # cannot outlive an interrupted kubectl exec for long.
  # shellcheck disable=SC2016
  superuser_pgpass | in_pod 'end=$(( $(date +%s) + $3 ))
while [ "$(date +%s)" -lt "$end" ]; do
  t0=$(date +%s%3N); ts=$(date -u +%H:%M:%S.%3N)
  r=$('"${PSQL_ONE}"')
  printf "%s  %5sms  %s\n" "$ts" "$(( $(date +%s%3N) - t0 ))" "$r"
  sleep 1
done' 5000 "${QUERY}" "${SECONDS_ARG}" | name_ips
  ;;

pgbouncer)
  echo "pgbouncer: admin console on ${PGBOUNCER_HOST}:6432 as pgbouncer_stats"
  # shellcheck disable=SC2016
  userlist_pgpass | in_pod '
P="psql -X -q -P pager=off -h '"${PGBOUNCER_HOST}"' -p 6432"
echo "== SHOW CONFIG"
$P -U pgbouncer_stats -d pgbouncer -c "SHOW CONFIG" 2>&1
echo "== SHOW DATABASES"
$P -U pgbouncer_stats -d pgbouncer -c "SHOW DATABASES" 2>&1
echo "== SHOW POOLS"
$P -U pgbouncer_stats -d pgbouncer -c "SHOW POOLS" 2>&1
echo "== Login as wallet_writer on wallet_rw through PgBouncer (prints the role name, or the login error)"
$P -A -t -U wallet_writer -d wallet_rw -c "SELECT current_user" 2>&1 || echo "(psql exit $?)"
'
  ;;

stats)
  read -r hp _ <<< "$(haproxy_pod)"
  [[ -n "${hp}" ]] || die "no HAProxy pod in namespace ${NS}"
  echo "HAProxy pod ${hp}, $(date -u +%FT%TZ)"
  stats_table "${hp}" "${WORK}/now"
  print_table "${WORK}/now"
  ;;

steady)
  read -r hp uid0 <<< "$(haproxy_pod)"
  [[ -n "${hp}" ]] || die "no HAProxy pod in namespace ${NS}"
  start="$(date -u +%FT%TZ)"
  stats_table "${hp}" "${WORK}/start"
  wretr_table "${WORK}/start.csv" "${WORK}/start.wretr"
  echo "steady: HAProxy pod ${hp}; window ${SECONDS_ARG} s from ${start}"
  echo "-- start"; print_table "${WORK}/start"
  echo "-- start wretr"; column -t "${WORK}/start.wretr"
  sleep "${SECONDS_ARG}"
  read -r hp1 uid1 <<< "$(haproxy_pod)"
  [[ "${uid1}" == "${uid0}" ]] || die "HAProxy pod changed during the window (${hp} -> ${hp1}): FAIL"
  steady_end "${hp}" "${start}" "${SECONDS_ARG}"
  ;;

steady-finish)
  # The start of an earlier `steady` check, from its output (correction 14).
  read -r hp start win < <(sed -n 's/^steady: HAProxy pod \([^;]*\); window \([0-9]*\) s from \(.*\)$/\1 \3 \2/p' "${FINISH_FILE}")
  [[ -n "${hp}" && -n "${start}" && -n "${win}" ]] || die "steady-finish: no 'steady: HAProxy pod ...' line in ${FINISH_FILE}"
  awk '/^-- start$/ {f = 1; next} /^-- start wretr$/ {exit} f && $1 != "BACKEND" && NF >= 6' "${FINISH_FILE}" > "${WORK}/start"
  awk '/^-- start wretr$/ {f = 1; next} f && /^(--|Terminated)/ {exit} f && NF == 3' "${FINISH_FILE}" > "${WORK}/start.wretr"
  [[ -s "${WORK}/start" && -s "${WORK}/start.wretr" ]] || die "steady-finish: no start tables in ${FINISH_FILE}"
  read -r hp1 _ <<< "$(haproxy_pod)"
  [[ "${hp1}" == "${hp}" ]] || die "HAProxy pod is ${hp1:-none} now, not ${hp} as at the window start: FAIL"
  now_s="$(date -u +%s)"; start_s="$(date -u -d "${start}" +%s)"
  need=$(( now_s - start_s ))
  (( need >= win )) || die "steady-finish: the planned window (${win} s from ${start}) has not ended yet"
  echo "steady-finish: HAProxy pod ${hp}; window ${win} s from ${start} (from ${FINISH_FILE##*/}); end read now, ${need} s after the start"
  echo "-- start (from the file)"; print_table "${WORK}/start"
  echo "-- start wretr (from the file)"; column -t "${WORK}/start.wretr"
  steady_end "${hp}" "${start}" "${need}"
  ;;
esac
