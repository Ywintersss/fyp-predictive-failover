"""Writes the committed, trimmed rescoring fixtures from docs/evidence
(brief P7 2.3.6). Run from infra/analysis: `uv run python tests/fixtures/make_fixtures.py`.

Per run: <run_id>/control-plane.jsonl with only the fields rescoring reads
(no cluster bodies, no member addresses), and <run_id>/params.json with the
run's own parameter set from ${EV}.control-plane.json (rule 6.4).
"""

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from runs import ARMED, EVIDENCE  # noqa: E402

KEEP = (
    "seq",
    "run_id",
    "params_id",
    "mode",
    "threshold",
    "decision",
    "crossed",
    "score",
    "wall_ns",
    "mono_ns",
    "window_s",
    "signals",
)


def main() -> None:
    for r in ARMED:
        out = HERE / r.run_id
        out.mkdir(exist_ok=True)
        src = EVIDENCE / "runs" / r.run_id / "control-plane.jsonl"
        with open(src, encoding="utf-8") as fin, open(out / "control-plane.jsonl", "w", encoding="utf-8") as fout:
            for line in fin:
                if line.strip():
                    rec = json.loads(line)
                    fout.write(json.dumps({k: rec[k] for k in KEEP if k in rec}, sort_keys=True) + "\n")
        st = json.loads((EVIDENCE / f"{r.ev}.control-plane.json").read_text())
        (out / "params.json").write_text(
            json.dumps(
                {
                    "run_id": r.run_id,
                    "label": r.label,
                    "source": f"docs/evidence/{r.ev}.control-plane.json",
                    "params": st["params"],
                },
                indent=1,
                sort_keys=True,
            )
            + "\n"
        )
        print(out.name, (out / "control-plane.jsonl").stat().st_size)


if __name__ == "__main__":
    main()
