"""Every route's answers and envelopes, and the demo key with its lockout (plan 5.2)."""

import logging

from conftest import KEY, Harness, assert_envelope

KEYED = [
    ("GET", "/api/demo/auth", None),
    ("POST", "/api/demo/runs", {"arm": "reactive", "scenario": "slow-recovers"}),
    ("POST", "/api/demo/runs/current/fault", None),
    ("POST", "/api/demo/runs/current/decision", {"decision": "approve"}),
    ("POST", "/api/demo/runs/current/abort", None),
]


async def call(h: Harness, method: str, path: str, body, key):
    headers = {"X-Demo-Key": key} if key is not None else {}
    return await h.client.request(method, path, headers=headers, json=body)


def test_healthz_always_200_and_status_while_startup_check(tmp_path, run_async):
    async def go():
        h = Harness(tmp_path)
        try:
            r = await h.client.get("/healthz")
            assert r.status_code == 200
            s = (await h.client.get("/api/demo/status")).json()
            assert s["phase"] == "blocked"
            assert s["message"] == "Startup check in progress"
            err = assert_envelope(await h.start(), 503, "DEMO_BLOCKED")
            assert err["message"] == "Startup check in progress"
            assert err["retryable"] is True
            await h.ready()
            s = (await h.client.get("/api/demo/status")).json()
            assert s["phase"] == "idle" and s["message"] is None
            assert s["fault_enabled"] is False and s["milestones"] == [] and s["report"] is None
        finally:
            await h.close()

    run_async(go())


def test_idle_answers(tmp_path, run_async):
    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            assert (await h.get("/api/demo/auth", key=KEY)).status_code == 204
            assert_envelope(await h.client.get("/api/demo/live"), 404, "DEMO_NOT_RUNNING")
            assert_envelope(await h.client.get("/api/demo/live?after_s=3"), 404, "DEMO_NOT_RUNNING")
            assert_envelope(await h.client.get("/api/demo/live?after_s=x"), 422, "VALIDATION_ERROR")
            assert_envelope(await h.post("/api/demo/runs/current/fault"), 409, "DEMO_WRONG_PHASE")
            err = assert_envelope(await h.post("/api/demo/runs/current/abort"), 409, "DEMO_NOT_RUNNING")
            assert err["retryable"] is False
        finally:
            await h.close()

    run_async(go())


def test_bad_bodies_are_422_envelopes(tmp_path, run_async):
    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            for body in ({"arm": "both", "scenario": "slow-recovers"},
                         {"arm": "reactive"},
                         {"arm": "reactive", "scenario": "slow-recovers", "theta": 0.1},
                         None):
                r = await h.post("/api/demo/runs", json_body=body)
                assert_envelope(r, 422, "VALIDATION_ERROR")
                assert "detail" not in r.json()
            assert h.ctl.phase == "idle"
        finally:
            await h.close()

    run_async(go())


def test_request_ids_are_fresh(tmp_path, run_async):
    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            ids = {assert_envelope(await h.client.get("/api/demo/live"), 404, "DEMO_NOT_RUNNING")["request_id"]
                   for _ in range(5)}
            assert len(ids) == 5
        finally:
            await h.close()

    run_async(go())


def test_missing_key_is_422_on_every_keyed_route_and_not_counted(tmp_path, run_async):
    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            for _ in range(3):
                for method, path, body in KEYED:
                    err = assert_envelope(await call(h, method, path, body, None), 422, "VALIDATION_ERROR")
                    assert "X-Demo-Key" in err["message"]
            # 15 missing keys later: no lockout.
            assert (await h.get("/api/demo/auth", key=KEY)).status_code == 204
        finally:
            await h.close()

    run_async(go())


def test_wrong_key_401_then_lockout_429_and_expiry(tmp_path, run_async):
    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            for i in range(5):
                h.clock.t += 1
                err = assert_envelope(await h.get("/api/demo/auth", key=f"wrong-{i}"), 401, "DEMO_BAD_KEY")
                assert err["retryable"] is False
            # Locked: every keyed route answers 429, the correct key included.
            for method, path, body in KEYED:
                err = assert_envelope(await call(h, method, path, body, KEY), 429, "DEMO_RATE_LIMITED")
                assert err["retryable"] is True
            assert h.ctl.phase == "idle"  # the Start above never ran
            h.clock.t += 59.9
            assert_envelope(await h.get("/api/demo/auth", key=KEY), 429, "DEMO_RATE_LIMITED")
            h.clock.t += 0.1  # 60 s after the fifth wrong key
            assert (await h.get("/api/demo/auth", key=KEY)).status_code == 204
            # The count starts over: one wrong key is a 401, not a lockout.
            assert_envelope(await h.get("/api/demo/auth", key="wrong"), 401, "DEMO_BAD_KEY")
            assert (await h.get("/api/demo/auth", key=KEY)).status_code == 204
        finally:
            await h.close()

    run_async(go())


def test_wrong_keys_spread_over_more_than_60s_do_not_lock(tmp_path, run_async):
    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            for i in range(8):
                h.clock.t += 16  # 4 wrong keys at most in any 60 s
                assert_envelope(await h.get("/api/demo/auth", key=f"wrong-{i}"), 401, "DEMO_BAD_KEY")
            assert (await h.get("/api/demo/auth", key=KEY)).status_code == 204
        finally:
            await h.close()

    run_async(go())


def test_missing_keys_during_lockout_and_mixed_with_wrong(tmp_path, run_async):
    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            for i in range(4):
                await h.get("/api/demo/auth", key=f"wrong-{i}")
                assert_envelope(await h.get("/api/demo/auth"), 422, "VALIDATION_ERROR")
            assert (await h.get("/api/demo/auth", key=KEY)).status_code == 204  # 4 wrong: not locked
            await h.get("/api/demo/auth", key="wrong-5")
            assert_envelope(await h.get("/api/demo/auth", key=KEY), 429, "DEMO_RATE_LIMITED")
            # A missing key is still a 422 during the lockout (header validation comes first).
            assert_envelope(await h.get("/api/demo/auth"), 422, "VALIDATION_ERROR")
        finally:
            await h.close()

    run_async(go())


def test_no_key_file_is_401_and_status_says_so(tmp_path, run_async):
    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            h.settings.key_file.unlink()
            for method, path, body in KEYED:
                err = assert_envelope(await call(h, method, path, body, KEY), 401, "DEMO_BAD_KEY")
                assert "No demo key is configured" in err["message"]
            s = (await h.client.get("/api/demo/status")).json()
            assert "No demo key is configured" in s["message"]
            # An empty file counts as no key; it is not a lockout either.
            h.settings.key_file.write_text("  \n")
            for _ in range(6):
                assert_envelope(await h.get("/api/demo/auth", key=KEY), 401, "DEMO_BAD_KEY")
            h.settings.key_file.write_text(KEY)
            assert (await h.get("/api/demo/auth", key=KEY)).status_code == 204
            assert (await h.client.get("/api/demo/status")).json()["message"] is None
        finally:
            await h.close()

    run_async(go())


def test_key_file_changed_between_requests(tmp_path, run_async):
    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            assert (await h.get("/api/demo/auth", key=KEY)).status_code == 204
            h.settings.key_file.write_text("wxyz-0000-1111\n")
            assert_envelope(await h.get("/api/demo/auth", key=KEY), 401, "DEMO_BAD_KEY")
            assert (await h.get("/api/demo/auth", key="wxyz-0000-1111")).status_code == 204
            # Whitespace around the given key is ignored as in the file.
            assert (await h.get("/api/demo/auth", key=" wxyz-0000-1111 ")).status_code == 204
        finally:
            await h.close()

    run_async(go())


def test_keys_never_logged_or_echoed(tmp_path, run_async, caplog):
    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            texts = []
            for k in ("guess-secret-1", KEY):
                r = await h.get("/api/demo/auth", key=k)
                texts.append(r.text)
            r = await h.post("/api/demo/runs", key="guess-secret-2", json_body={"arm": "x"})
            texts.append(r.text)
            texts.append((await h.client.get("/api/demo/status")).text)
            return texts
        finally:
            await h.close()

    with caplog.at_level(logging.DEBUG):
        texts = run_async(go())
    blob = "\n".join(texts) + "\n" + caplog.text
    for secret in ("guess-secret-1", "guess-secret-2", KEY):
        assert secret not in blob
