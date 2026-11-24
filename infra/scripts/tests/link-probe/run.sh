#!/usr/bin/env bash
# Tests of infra/scripts/link-probe.sh (brief P5-S3 Section 10 corrections
# 34.4 and 39.2 to 39.4). No cluster.
#
# Part 1, the whole script against a fake kubectl (fake-kubectl):
#   spdy-fast   websockets 20 KB/s per stream, SPDY 40 KB/s, no total cap:
#               both LINK PROBE lines, RECOMMEND: COPY_EXEC_SPDY=1 and
#               COPY_WORKERS=6 (4 streams = 4 x 1 stream), the estimate with
#               setup at chunk 32768, workers 6, every stream "end: complete"
#   capped      both 20 KB/s, the rate shared among running streams (a total
#               cap): COPY_EXEC_SPDY=0, COPY_WORKERS=4
#   exit        always 0
# Part 2, estimate() cut out of the script, on fixed figures (correction
# 39.2's rule: S = the largest of 32, 16, 8, 4 KiB with T + S/r <= 12 s;
# total = min(W * S / (T + S/r), z4)):
#   T 1.53 s, r 6000, z4 23700, W 4  -> S 32768, total 18,750 B/s
#   T 5.68 s, r 1500, z4 6000,  W 6  -> S 8192 (11.14 s), total 4,412 B/s
#   T 11.23 s, r 700, z4 3000,  W 4  -> no size fits, S 4096
#   T 2.54 s, r 700,  z4 2500,  W 6  -> S 4096, total capped at 2500
#
# Exit: 0 all pass; 1 a case failed. Usage: infra/scripts/tests/link-probe/run.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="${HERE}/../../link-probe.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
mkdir -p "${TMP}/bin" "${TMP}/state"
cp "${HERE}/fake-kubectl" "${TMP}/bin/kubectl"
fail=0
ok() { echo "PASS $1: $2"; }
bad() { echo "FAIL $1: $2"; sed 's/^/    | /' "${TMP}/$1.out"; fail=1; }
has() { grep -qE "$2" "${TMP}/$1.out"; }

# The probe writes its evidence under <git top level>/docs/evidence/: run it
# from an empty repository in TMP, so nothing lands in this one.
git init -q "${TMP}/repo"
probe() { # name env...
  local name="$1"; shift
  rm -f "${TMP}/state"/*
  ( cd "${TMP}/repo" && env PATH="${TMP}/bin:${PATH}" KUBECONFIG=/dev/null LP_SERVER=https://127.0.0.1:6443 LP_GET_BYTES=1600000 \
      LP_STATE="${TMP}/state" LP_T=0.3 EV_DIR_NAME=probe-test "$@" "${PROBE}" ) > "${TMP}/${name}.out" 2>&1
  RC=$?
}

probe spdy-fast LP_WS_RATE=20000 LP_SPDY_RATE=40000
if [[ "${RC}" -eq 0 ]] && has spdy-fast '^LINK PROBE: GET [0-9.]+ KB/s; EXEC 1 stream [0-9.]+ KB/s, 4 streams [0-9.]+ KB/s together$' \
   && has spdy-fast '^LINK PROBE SPDY: EXEC 1 stream [0-9.]+ KB/s, 4 streams [0-9.]+ KB/s together$' \
   && has spdy-fast '^RECOMMEND: COPY_EXEC_SPDY=1$' && has spdy-fast '^RECOMMEND: COPY_WORKERS=6$' \
   && has spdy-fast '^COPY-OUT ESTIMATE \(with setup\): [0-9.]+ min per candidate, chunk 32768, workers 6$' \
   && has spdy-fast '^COPY-OUT ESTIMATE: [0-9.]+ min per candidate' \
   && [[ "$(grep -c 'end: complete' "${TMP}/spdy-fast.out")" -eq 10 ]] && has spdy-fast '^   \(protocol spdy;'; then
  ok spdy-fast "$(grep -E '^(LINK PROBE SPDY|COPY-OUT ESTIMATE \(with)' "${TMP}/spdy-fast.out" | tr '\n' ' ')"
else bad spdy-fast "rc ${RC}"; fi

probe capped LP_WS_RATE=20000 LP_SPDY_RATE=20000 LP_SHARE=1
if [[ "${RC}" -eq 0 ]] && has capped '^RECOMMEND: COPY_EXEC_SPDY=0 ' && has capped '^RECOMMEND: COPY_WORKERS=4$' \
   && has capped '^COPY-OUT ESTIMATE \(with setup\): [0-9.]+ min per candidate, chunk 32768, workers 4$'; then
  ok capped "$(grep -E '^LINK PROBE: ' "${TMP}/capped.out")"
else bad capped "rc ${RC}"; fi

# Part 2: estimate() as written in the script.
sed -n '/^SIZES = /,/^    return dict(S=S/p' "${PROBE}" > "${TMP}/estimate.py"
grep -q '^def estimate' "${TMP}/estimate.py" || { echo "FAIL estimate: not found in link-probe.sh"; exit 1; }
python3 -I - "${TMP}/estimate.py" <<'PY' || fail=1
import sys
cand = 4600000
src = open(sys.argv[1]).read()
exec(src)
cases = [  # T, r, z4, W -> S, fits, total
    (1.53, 6000, 23700, 4, 32768, True, 4 * 32768 / (1.53 + 32768 / 6000)),
    (5.68, 1500, 6000, 6, 8192, True, 6 * 8192 / (5.68 + 8192 / 1500)),
    (11.23, 700, 3000, 4, 4096, False, 4 * 4096 / (11.23 + 4096 / 700)),
    (2.54, 700, 2500, 6, 4096, True, 2500.0),
]
bad = 0
for T, r, z4, W, S, fits, total in cases:
    e = estimate(T, r, z4, W)
    good = e["S"] == S and e["fits"] == fits and abs(e["total"] - total) < 0.01
    print(f"{'PASS' if good else 'FAIL'} estimate T {T} r {r} z4 {z4} W {W}: chunk {e['S']}, fits {e['fits']}, "
          f"{e['total']:.0f} B/s, {e['minutes']:.1f} min (want chunk {S}, fits {fits}, {total:.0f} B/s)")
    bad |= not good
sys.exit(bad)
PY

if [[ "${fail}" -eq 0 ]]; then echo "LINK-PROBE TESTS: ALL PASS"; else echo "LINK-PROBE TESTS: FAIL"; fi
exit "${fail}"
