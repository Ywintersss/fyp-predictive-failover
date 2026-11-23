#!/usr/bin/env bash
# Reruns loadgen-run.sh's step 7 verdicts, and the steady-run STABLE verdict,
# on the recorded runs and compares them with what those runs printed (brief
# P5-S3 4.5 item 7, Section 10 correction 2). No cluster: both python blocks
# are extracted from loadgen-run.sh as committed and run on the evidence
# files (acks.jsonl, manifest.json, db-before/after, services-before/after,
# the pre and post snapshots).
#
# The step 2 runs (P5-S2: kind 81a3 steady and daec switchover, EKS d50b
# steady and 0e96 switchover) must reproduce every recorded step 7 line
# exactly: name, PASS/FAIL and detail. The step 7 runs of P4-S7 (4d95, 1c6f,
# 4e53, 6eb1) were printed by earlier code (one verdict has since been
# renamed, item 84.2), so for them the name and PASS/FAIL must match.
# One known difference, printed as such: run 4d95's "services served requests"
# is FAIL with the current code although it printed PASS, because its service
# files predate the ready column (P5-S2 4.8 item 6, notes 21 Nov 2026).
# STABLE (P5-S3 4.7): every steady run with both snapshots must give
# STABLE: PASS; every switchover run must give STABLE: FAIL (its leader
# changed), which tests the comparison itself.
#
# The run folders are git-ignored. When any of the four step 2 runs is
# missing, the test prints "SKIP: evidence not present" and exits 0; it
# never passes on missing data.
#
# Exit: 0 all pass (or SKIP); 1 a verdict differs.
# Usage: infra/scripts/tests/step7-verdicts/run.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "${HERE}/../../../.." && pwd)"
LR="${REPO}/infra/scripts/loadgen-run.sh"
EVD="${REPO}/docs/evidence"
SERVICES="account transaction query notification"
REQUIRED="20261121-162302-p5s2kind-loadgen-steady 20261121-162628-p5s2kind-loadgen-switchover 20261121-173120-p5s2-loadgen-steady 20261121-180807-p5s2-loadgen-switchover"
OLDER="20261115-074326-p4s7-loadgen-steady 20261115-082757-p4s7-loadgen-switchover 20261115-114948-p4s7-loadgen-steady 20261115-121947-p4s7-loadgen-switchover"

run_dir() { sed -n 's/^4\. run \(r-[^ ]*\) started.*/\1/p' "$1.txt" | head -n 1; }
for ev in ${REQUIRED}; do
  e="${EVD}/${ev}"
  id=""
  if [[ -f "${e}.txt" ]]; then id="$(run_dir "${e}")"; fi
  for f in "${e}.txt" "${e}.db-before.txt" "${e}.db-after.txt" "${e}.services-before.txt" "${e}.services-after.txt" \
           "${EVD}/runs/${id:-none}/acks.jsonl" "${EVD}/runs/${id:-none}/manifest.json"; do
    if [[ ! -s "${f}" ]]; then
      echo "SKIP: evidence not present (${f#"${REPO}/"})"
      exit 0
    fi
  done
done

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
awk '/step7.tsv" <<.PY./ {f = 1; next} f && /^PY$/ {exit} f' "${LR}" > "${TMP}/step7.py"
awk '/STABLE_LINE=.*<<.PY./ {f = 1; next} f && /^PY$/ {exit} f' "${LR}" > "${TMP}/stable.py"
[[ -s "${TMP}/step7.py" && -s "${TMP}/stable.py" ]] || { echo "could not extract the step 7 or STABLE block from loadgen-run.sh" >&2; exit 1; }

fail=0
for ev in ${REQUIRED} ${OLDER}; do
  e="${EVD}/${ev}"
  strict=no; [[ " ${REQUIRED} " == *" ${ev} "* ]] && strict=yes
  if [[ ! -s "${e}.txt" || ! -s "${e}.db-after.txt" ]]; then echo "== ${ev}: not present, skipped (not a required run)"; continue; fi
  id="$(run_dir "${e}")"
  mode="${ev##*-loadgen-}"
  echo "== ${ev} (${id}, ${mode}, $([[ "${strict}" == yes ]] && echo "name, verdict and detail" || echo "name and verdict"))"
  python3 -I "${TMP}/step7.py" "${mode}" "${EVD}/runs/${id}/acks.jsonl" "${EVD}/runs/${id}/manifest.json" \
    "${e}.db-before.txt" "${e}.db-after.txt" "${e}.services-before.txt" "${e}.services-after.txt" "${SERVICES}" > "${TMP}/got.tsv"
  python3 -I - "${TMP}/got.tsv" "${e}.txt" "${strict}" "${ev}" <<'PY' || fail=1
import re, sys
got_p, ev_p, strict, ev = sys.argv[1], sys.argv[2], sys.argv[3] == "yes", sys.argv[4]
# (run, verdict) -> (the current code's result, why it differs from the record)
KNOWN = {("20261115-074326-p4s7-loadgen-steady", "services served requests"):
         ("FAIL", "known: its service files predate the ready column (P5-S2 4.8 item 6)")}
RENAMED = {"rows match acknowledgements": "transfer rows match acknowledgements"}  # item 84.2
rec = {}
for line in open(ev_p, encoding="utf-8"):
    m = re.match(r"^step 7 check, (.*?): (PASS|FAIL)  (.*)$", line.rstrip("\n"))
    if m:
        rec[RENAMED.get(m.group(1), m.group(1))] = (m.group(2), m.group(3), m.group(1))
got = {}
for line in open(got_p, encoding="utf-8"):
    name, ok, detail = line.rstrip("\n").split("\t", 2)
    got[name] = ("PASS" if ok == "true" else "FAIL", detail)
bad = 0
if set(got) != set(rec):
    print(f"   FAIL verdict names differ: computed {sorted(got)}, recorded {sorted(rec)}")
    bad = 1
for name in sorted(set(got) & set(rec)):
    gm, gd = got[name]
    rm, rd, rname = rec[name]
    same = gm == rm and (not strict or gd == rd)
    k = KNOWN.get((ev, name))
    if k and not same and gm == k[0]:
        print(f"   PASS {name}: {gm} (recorded {rm}; {k[1]})")
        continue
    print(f"   {'PASS' if same else 'FAIL'} {name}: {gm} (recorded {rm}{', detail identical' if strict and gd == rd else ''}{', recorded as ' + repr(rname) if rname != name else ''})")
    if not same:
        bad = 1
        if strict and gd != rd:
            print(f"      computed: {gd}\n      recorded: {rd}")
sys.exit(bad)
PY
  # STABLE on the run's own snapshots (steady: PASS; switchover: FAIL, the leader changed).
  pre="$(jq -r '.snapshot_pre // ""' "${e}.meta.json" 2>/dev/null || true)"
  post="$(sed -n 's/^6c\. snapshot (post): \(.*\)$/\1/p' "${e}.txt" | tail -n 1)"
  if [[ -n "${pre}" && -s "${REPO}/${pre}" && -n "${post}" && -s "${REPO}/${post}" ]]; then
    line="$(python3 -I "${TMP}/stable.py" "${REPO}/${pre}" "${REPO}/${post}")"
    want="STABLE: PASS"; [[ "${mode}" == switchover ]] && want="STABLE: FAIL"
    if [[ "${line}" == "${want}"* ]]; then echo "   PASS stable check: ${line}"; else echo "   FAIL stable check: ${line} (want ${want})"; fail=1; fi
  else
    echo "   stable check: no pre/post snapshot pair, not run"
  fi
done
if [[ "${fail}" -eq 0 ]]; then echo "STEP7-VERDICT TESTS: ALL PASS"; else echo "STEP7-VERDICT TESTS: FAIL"; fi
exit "${fail}"
