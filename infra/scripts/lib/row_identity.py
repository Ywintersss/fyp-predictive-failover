"""Per-row data loss of one run: acknowledged transfers against the
database's transfer rows, by id (brief P5-S3 Section 10 correction 19).

transactions.id is the client's request_id: the load generator sends its
request_id as the transfer body's "id" (infra/loadgen/loadgen/run.py:179-182),
the column has no default, and on run daec all 10413 acknowledged request_ids
matched the 10413 rows exactly (Stop 1, section 7). A reset leaves
transactions empty before every run (every recorded db-before shows
transactions=0), so after a run the transfer rows are the run's own.

    python3 -I row_identity.py --acks ACKS --pod POD --pass-file F --out-dir D
        [--ns data] [--chunk 2000]

1. Database, one short exec (timeout 20): count and md5 of the sorted
   lower-case ids of every kind='transfer' row, joined by newlines.
   Sorting is by the uuid type (byte order), which is the lexical order of
   the lower-case text, so Python's sorted() gives the same sequence.
2. acks.jsonl: the same over the acknowledged transfers' request_id.
3. Equal: ROWS BY ID: PASS, data loss 0.
4. Different: the DB ids in chunks, keyset by id (WHERE id > last ORDER BY id
   LIMIT chunk, at most 2000), each one exec under timeout 20 (3 attempts),
   saved as D/chunk-NNNN.txt. Then (a) acked but missing: the data loss;
   (b) present but never acked. FAIL if (a) is not empty, or if an id in (b)
   is not a transfer the run sent and saw end without an acknowledgement.
   Both lists go to D/acked-missing.txt and D/present-not-acked.txt.
Prints the counts, `data_loss=<n>` and the verdict line
`ROWS BY ID: PASS|FAIL <detail>`, and writes D/result.json.

The password reaches the pod on stdin only, as loadgen-run.sh's db_counts.
Exit: 0 PASS; 1 FAIL; 2 the check could not run (a read failed).
"""
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys

UUID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
TRIES, TIMEOUT_S = 3, 20
# As db_counts in loadgen-run.sh: psql in the Patroni container through
# HAProxy :5000 to the primary, superuser, database wallet; the password on
# stdin into a private PGPASSFILE; the SQL as $1.
POD_SH = r'''umask 077
PGPASSFILE="$(mktemp)"; export PGPASSFILE
trap 'rm -f "$PGPASSFILE"' EXIT
cat > "$PGPASSFILE"
PGCONNECT_TIMEOUT=2 psql -X -A -t -q -F " " -v ON_ERROR_STOP=1 -U postgres -d wallet -h haproxy.data.svc.cluster.local -p 5000 -c "$1"'''
DIGEST_SQL = ("SELECT count(*), md5(coalesce(string_agg(lower(id::text), E'\\n' ORDER BY id), '')) "
              "FROM transactions WHERE kind = 'transfer'")


def digest(ids):
    s = sorted(ids)
    return len(s), hashlib.md5("\n".join(s).encode()).hexdigest()


class Db:
    def __init__(self, ns, pod, pass_file):
        self.ns, self.pod = ns, pod
        self.secret = open(pass_file, "rb").read()
        self.execs = 0

    def query(self, sql, what):
        cmd = ["kubectl", "-n", self.ns, "exec", "-i", self.pod, "-c", "patroni", "--", "sh", "-c", POD_SH, "sh", sql]
        last = ""
        for n in range(1, TRIES + 1):
            self.execs += 1
            try:
                r = subprocess.run(cmd, input=self.secret, capture_output=True, timeout=TIMEOUT_S)
                if r.returncode == 0:
                    return r.stdout.decode()
                last = f"exit {r.returncode}: {r.stderr.decode(errors='replace').strip()[-200:]}"
            except subprocess.TimeoutExpired:
                last = f"timeout {TIMEOUT_S} s"
            print(f"   retry {n}/{TRIES} {what}: {last}", flush=True)
        raise RuntimeError(f"{what}: {TRIES} attempts failed, last: {last}")


def fetch_ids(db, out_dir, chunk):
    """Keyset fetch of every transfer row id into out_dir/chunk-NNNN.txt."""
    ids, last, n = [], None, 0
    while True:
        cond = f" AND id > '{last}'::uuid" if last else ""
        sql = f"SELECT lower(id::text) FROM transactions WHERE kind = 'transfer'{cond} ORDER BY id LIMIT {chunk}"
        rows = [l.strip() for l in db.query(sql, f"chunk {n + 1}").splitlines() if l.strip()]
        bad = [r for r in rows if not UUID.match(r)]
        if bad:
            raise RuntimeError(f"chunk {n + 1}: not a lower-case uuid: {bad[0]!r}")
        if rows and last and rows[0] <= last:
            raise RuntimeError(f"chunk {n + 1}: keyset did not advance ({rows[0]} after {last})")
        n += 1
        with open(os.path.join(out_dir, f"chunk-{n:04d}.txt"), "w", encoding="utf-8") as fh:
            fh.writelines(r + "\n" for r in rows)
        ids.extend(rows)
        if len(rows) < chunk:
            return ids, n
        last = rows[-1]


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--acks", required=True)
    ap.add_argument("--pod", required=True)
    ap.add_argument("--pass-file", required=True)
    ap.add_argument("--out-dir", required=True)
    ap.add_argument("--ns", default="data")
    ap.add_argument("--chunk", type=int, default=2000)
    a = ap.parse_args(argv)
    if not 1 <= a.chunk <= 2000:
        sys.exit("--chunk must be 1 to 2000")
    os.makedirs(a.out_dir, exist_ok=True)

    rows = [json.loads(l) for l in open(a.acks, encoding="utf-8") if l.strip()]
    tr = [r for r in rows if r["op"] == "transfer"]
    acked = {r["request_id"].lower() for r in tr if r["outcome"] == "ack"}
    # Sent and ended without an acknowledgement: may have committed (timeouts,
    # connection errors, 500s). A request never sent cannot have committed.
    may = {r["request_id"].lower() for r in tr if r["outcome"] != "ack" and r["sent_mono_ns"] is not None}
    sent_all = {r["request_id"].lower() for r in tr}
    a_n, a_md5 = digest(acked)
    res = {"acked_transfers": a_n, "acked_md5": a_md5, "sent_not_acked": len(may)}

    db = Db(a.ns, a.pod, a.pass_file)
    try:
        out = db.query(DIGEST_SQL, "digest").split()
        d_n, d_md5 = int(out[0]), out[1]
    except Exception as e:
        print(f"ROWS BY ID: NOT CHECKED (database digest failed: {e})")
        print("data_loss=unknown")
        return 2
    res.update(db_transfer_rows=d_n, db_md5=d_md5)
    print(f"database: {d_n} transfer rows, md5 {d_md5}; acks.jsonl: {a_n} acknowledged transfers, md5 {a_md5}")
    if (d_n, d_md5) == (a_n, a_md5):
        res.update(verdict="PASS", data_loss=0, present_not_acked=0, fetched=False, execs=db.execs)
        line = f"ROWS BY ID: PASS ({a_n} ids, count and md5 equal on both sides), data loss 0"
    else:
        try:
            db_ids, chunks = fetch_ids(db, a.out_dir, a.chunk)
        except Exception as e:
            print(f"ROWS BY ID: NOT CHECKED (chunked fetch failed: {e})")
            print("data_loss=unknown")
            return 2
        dbs = set(db_ids)
        if len(dbs) != d_n:
            print(f"ROWS BY ID: NOT CHECKED (fetched {len(dbs)} distinct ids, the digest counted {d_n})")
            print("data_loss=unknown")
            return 2
        missing = sorted(acked - dbs)
        extra = sorted(dbs - acked)
        unexplained = [i for i in extra if i not in may]
        never_sent = [i for i in unexplained if i in sent_all]
        with open(os.path.join(a.out_dir, "acked-missing.txt"), "w", encoding="utf-8") as fh:
            fh.writelines(i + "\n" for i in missing)
        with open(os.path.join(a.out_dir, "present-not-acked.txt"), "w", encoding="utf-8") as fh:
            fh.writelines(i + ("\n" if i in may else "  NOT A TRANSFER THE RUN SENT AND SAW END WITHOUT AN ACK\n") for i in extra)
        ok = not missing and not unexplained
        res.update(verdict="PASS" if ok else "FAIL", data_loss=len(missing), present_not_acked=len(extra),
                   present_unexplained=len(unexplained), present_never_sent=len(never_sent),
                   fetched=True, chunks=chunks, execs=db.execs)
        print(f"fetched {len(db_ids)} ids in {chunks} chunks of at most {a.chunk} into {a.out_dir}")
        print(f"acked but missing {len(missing)} (data loss); present but never acked {len(extra)} "
              f"(of them not sent-and-unacknowledged by this run: {len(unexplained)}, "
              f"{len(never_sent)} of those never sent, {len(unexplained) - len(never_sent)} not in the run)")
        line = (f"ROWS BY ID: {'PASS' if ok else 'FAIL'} (acked but missing {len(missing)}, present but never acked "
                f"{len(extra)}, unexplained {len(unexplained)}), data loss {len(missing)}")
    with open(os.path.join(a.out_dir, "result.json"), "w", encoding="utf-8") as fh:
        json.dump(res, fh, indent=1, sort_keys=True)
        fh.write("\n")
    print(f"data_loss={res['data_loss']}")
    print(line)
    return 0 if res["verdict"] == "PASS" else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
