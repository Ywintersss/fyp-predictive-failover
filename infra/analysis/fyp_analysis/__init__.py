"""Offline analysis of FYP experiment runs (phase 7; D266, D315).

Stop A: load (load.py), injection (injection.py), the reference outcome
(outcome.py, D300), MTTR, disruption window and data loss (metrics.py), the
calibration figures (calibrate.py), the in-run validity check (validity.py,
D312) and the command line (cli.py). Replay, classification, reports and
plots are Stop D's.

Every time is on t_s: loadgen-0's monotonic clock from the run manifest's
schedule_start_mono_ns. Cluster wall-clock stamps reach t_s only through
infra/scripts/lib/issue_time.py, loaded by path and unchanged (libs.py).
"""
