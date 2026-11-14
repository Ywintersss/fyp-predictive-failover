# P4-S6 Phase A checkpoint: Load Generator 0.2.0

Written 2026-11-14. Branch `main`. At the user's request I pushed `main` up to `78bfa5a` on 11 Nov 2026 (`d5a707b..78bfa5a`); the brief's rule 0.4 says the user pushes, and this one push was the user's explicit instruction. `loadgen-image` built and pushed `fyp/loadgen:0.2.0-78bfa5a` on its first run. This report, its notes commit and the annotated tag `p4-s6-a-loadgen` are local only. No cluster exists, and nothing touched one.

## 1. Summary

- L1, `GET /api/loadgen/status`, answers any client with the contract's `LoadgenStatus`: exactly `state`, `run_id`, `ends_at`, `checked_at` (D201). The run routes stay local-only.
- Balance reads go to Q2 on the Query Service by default, and `LOADGEN_READ_URL` still overrides it (D202).
- The manifest's note says reads call Q2, which reads a replica through `wallet_ro` and refuses a primary with 503 (D185).
- Version `0.2.0`; `uv lock` changed only the package's own version line.
- 37 tests pass (34 before, 3 new).

### Commits

| Commit | Item | Subject |
|---|---|---|
| `dec3adf` | A.1 | docs: P4-S6 infrastructure brief, with the 11 Nov 2026 corrections |
| `fc32c83` | A.1 | docs: P4-S6 context pass (D143) |
| `0455679` | A.1, A.2 | docs: start P4-S6 notes, brief corrections and tool check |
| `1dca608` | 4.1.1 | loadgen: L1 GET /api/loadgen/status to any client, the contract's four LoadgenStatus fields only (D201) |
| `2d85e5d` | 4.1.2 | loadgen: default read URL is Q2 on the Query Service, LOADGEN_READ_URL still overrides (D202) |
| `1086c87` | 4.1.3 | loadgen: manifest note says balance reads call Q2, which reads a replica and refuses a primary (D185, D202) |
| `78bfa5a` | 4.1.4 | loadgen: version 0.2.0, lock updated (D184, D201, D202) |

The tests for 4.1 item 5 are in the commits of the items they cover.

## 2. Route table as built

Read from `app.routes` of `create_app()` at `78bfa5a`:

| Method | Path | Dependency | Answers |
|---|---|---|---|
| GET | `/healthz` | none | any client |
| GET | `/metrics` | none | any client |
| GET | `/api/loadgen/status` | none | any client; `response_model=LoadgenStatus` (L1, D201) |
| POST | `/runs` | `local_only` | 127.0.0.1 only, else 403 |
| GET | `/runs/current` | `local_only` | 127.0.0.1 only, else 403 (`RunStatus`, with the extra fields) |
| POST | `/runs/current/stop` | `local_only` | 127.0.0.1 only, else 403 |

## 3. One L1 response body

In process, through `httpx2.ASGITransport` with client address `10.244.0.9` (not local), server idle:

```
200 {"state":"idle","run_id":null,"ends_at":null,"checked_at":"2026-11-11T14:23:18.762936Z"}
```

## 4. Tests

`uv run pytest` in `infra/loadgen`: **37 passed** (34 before). New:

| Test | Checks |
|---|---|
| `test_l1_answers_any_client_with_the_four_contract_fields` | A client at 10.244.0.9 gets exactly the four fields: `idle` with `run_id` null before a run, `running` with the started run's `run_id` during one. During that run the same client gets 403 from `GET /runs/current`, `POST /runs` and `POST /runs/current/stop`. |
| `test_default_read_url_is_q2` | `DEFAULT_READ_URL` is the Q2 URL, contains `{account_id}`, and is `Settings()`'s default. |
| `test_manifest_read_target_and_note_name_q2` | A 1 s run against the stub: the manifest's `balance_read` target is `GET .../api/query/accounts/{account_id}`, the note names Q2 and D185, and every GET the stub saw was on `/api/query/accounts/`. |

The existing `test_run_routes_answer_only_localhost` still passes. Ruff (not a project gate) reports the same 5 findings before and after these commits, none in new code.

## 5. Image

From the `loadgen-image` job summary, run on `78bfa5a1f1b095c1a92db9acfcedafe90807e5ff`, first attempt (**CI loops: 1**, no failed run):

| Field | Value |
|---|---|
| Tag | `0.2.0-78bfa5a` |
| Index digest (pin this) | `sha256:3f0bf206f9e13a381be8c9c25a4e9c79ad93fde793630c3ceeaf3ab6f68ed3ce` |
| linux/amd64 | `sha256:7df0e32d7e983dad08a734005b6b6dbf23bbf65555f9734bb73f66f7cd8a6bfd`, self-check ok, Python 3.13.18 |
| linux/arm64 | `sha256:469f3ed954a574dc253b7869d43a5476db7ff2ab546976fe357d7928dd2c8654`, self-check ok, Python 3.13.18 |
| Test step | Python 3.13.15, uv 0.12.19 |
| Contract | `wallet-contract` 0.3.0, `contract-v0.3.0`, commit `ddea2526009c4faa9013d4bdb8ff54915666bb8f` |

Checked by me on 14 Nov 2026 with `docker buildx imagetools inspect`:
- the tag resolves to the index `sha256:3f0bf206...d3ce`, and the raw index hashes to that digest;
- the index lists linux/amd64 and linux/arm64 (plus the attestation manifest);
- both platform images carry revision `78bfa5a1f1b095c1a92db9acfcedafe90807e5ff`.

`pin-image.sh --dry-run fyp/loadgen 0.2.0-78bfa5a` resolves the same digest and would replace `sha256:bc66f887...e24f` in `infra/charts/loadgen/values-local.yaml`.

## 6. Choices the brief did not fix

1. **`ends_at` straight after a start.** It stays `null` until the run writes its start manifest (unchanged step 5 behaviour). The L1 test does not assert it.
2. **The context report's quoted heading.** The one middle dot (U+00B7) inside quoted command output is shown as `.`, with a line saying so (correction 7).

## 7. Next

1. Tag `p4-s6-a-loadgen` (local, annotated).
2. The user runs:
   ```
   infra/scripts/pin-image.sh fyp/wallet-services 0.2.0-256e24e
   infra/scripts/pin-image.sh fyp/loadgen 0.2.0-78bfa5a
   ```
   and commits nothing else. Phase B starts by checking both pins with `git log -2 -- infra/charts/*/values-local.yaml`.
