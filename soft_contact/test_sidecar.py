#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["mujoco==4.1.0", "numpy>=1.26"]
# ///
"""Live MuJoCo 4.1.0 integration & security tests for `soft_contact/mujoco_sidecar.py`.

Runs independently of `soft_contact/verify_policies.py` (zero circular imports) against an
ephemeral loopback `SidecarHTTPServer`, verifying:
  - `--policies-json` CLI parsing and fail-closed startup on tampered/missing policy bundles
  - `GET /health` `policies_loaded` and `policy_error` diagnostics
  - `POST /reset` & `POST /step` `control_mode` preservation (omitted and `null`)
  - chunk-size invariance (`500` x 1 vs `3`-step chunks on `diaper_soft_actuator_bench`)
  - loopback security guards (`403` non-loopback `Origin`, `403` CRLF/userinfo `Origin`,
    `403` non-loopback `Host` DNS rebinding, `415` `Content-Type`, `400` deep JSON /
    `1e309` / 400-digit integer `OverflowError` / invalid `control_mode`)
  - bounded extreme force (`1e308`) with clean follow-up `/reset` + `/step` recovery.

Usage:
  uv run soft_contact/test_sidecar.py
"""

from __future__ import annotations

import json
import socket
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from soft_contact import mujoco_sidecar as sidecar  # noqa: E402
from soft_contact import policy_runtime as pr  # noqa: E402


def _http_req_full(
    base: str,
    endpoint: str,
    raw_body: bytes | None = None,
    *,
    method: str = "POST",
    content_type: str = "application/json",
    origin: str | None = None,
    host: str | None = None,
) -> tuple[int, dict[str, str], dict[str, Any]]:
    headers: dict[str, str] = {}
    if raw_body is not None:
        headers["Content-Type"] = content_type
    if origin is not None:
        headers["Origin"] = origin
    if host is not None:
        headers["Host"] = host
    req = urllib.request.Request(f"{base}{endpoint}", data=raw_body, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            resp_headers = {k.lower(): v for k, v in resp.headers.items()}
            raw = resp.read().decode("utf-8").strip()
            return resp.status, resp_headers, (json.loads(raw) if raw else {})
    except urllib.error.HTTPError as err:
        resp_headers = {k.lower(): v for k, v in err.headers.items()}
        raw = err.read().decode("utf-8").strip()
        return err.code, resp_headers, (json.loads(raw) if raw else {})


def _http_req(
    base: str,
    endpoint: str,
    raw_body: bytes | None = None,
    *,
    method: str = "POST",
    content_type: str = "application/json",
    origin: str | None = None,
    host: str | None = None,
) -> tuple[int, dict[str, Any]]:
    status, _hdrs, data = _http_req_full(
        base,
        endpoint,
        raw_body,
        method=method,
        content_type=content_type,
        origin=origin,
        host=host,
    )
    return status, data


def run_sidecar_tests() -> int:
    benches_path = pr.DEFAULT_BENCHES_JSON
    policies_path = pr.DEFAULT_POLICIES_JSON

    # 1. CLI --policies-json parsing, validate_loopback_host, _truncate_log & canonicalize_loopback_origin unit checks
    parsed_args = sidecar.parse_args(
        ["--benches-json", str(benches_path), "--policies-json", str(policies_path)]
    )
    assert parsed_args.policies_json == policies_path
    try:
        sidecar.validate_loopback_host("0.0.0.0")
        raise AssertionError("validate_loopback_host must reject 0.0.0.0")
    except ValueError:
        pass
    assert len(sidecar._truncate_log("x" * 200, 160)) == 160
    assert sidecar.canonicalize_loopback_origin("http://127.0.0.1:8700") == "http://127.0.0.1:8700"
    assert sidecar.canonicalize_loopback_origin("http://127.0.0.1:8700\r\n Set-Cookie: x=1") is None
    assert sidecar.canonicalize_loopback_origin("http://evil.example@127.0.0.1:8700") is None
    assert sidecar.canonicalize_loopback_origin("http://127.0.0.1:8700/path") is None

    # 2. Fail-closed SidecarEngine & BenchRuntime startup checks (missing file, tampered xml_sha256, action_dim mismatch)
    benches_by_id = pr.load_benches_by_id(benches_path)
    valid_bundle = pr.load_and_validate_policy_bundle(policies_path, benches_path)
    mismatched_rt = sidecar.BenchRuntime(
        benches_by_id["bioprint_gripper_bench"],
        policy=valid_bundle["policies"]["drone_fixture_assembly_bench"],
    )
    assert mismatched_rt.policy_loaded is False
    assert "action_dim" in mismatched_rt.snapshot()["policy_error"]
    snap_mm = mismatched_rt.step(4.0, substeps=5, control_mode="neural_policy")
    assert snap_mm["control_mode"] == "manual_baseline" and "action_dim" in snap_mm["policy_error"]

    with tempfile.TemporaryDirectory() as td:
        td_path = Path(td)
        missing_engine = sidecar.SidecarEngine(benches_path, td_path / "missing_policies.json")
        mh = missing_engine.health()
        assert mh["policies_loaded"] == []
        assert "policy_file_not_found" in mh["policy_error"]
        snap_m = missing_engine.step("bioprint_gripper_bench", 4.0, substeps=10, control_mode="neural_policy")
        assert snap_m["control_mode"] == "manual_baseline" and snap_m["policy_loaded"] is False
        assert "policy_file_not_found" in snap_m["policy_error"]

        tampered = json.loads(policies_path.read_text(encoding="ascii"))
        tampered["policies"]["bioprint_gripper_bench"]["xml_sha256"] = "0" * 64
        tampered_path = td_path / "tampered_policies.json"
        tampered_path.write_text(json.dumps(tampered), encoding="ascii")
        bad_engine = sidecar.SidecarEngine(benches_path, tampered_path)
        bh = bad_engine.health()
        assert bh["policies_loaded"] == []
        assert len(bh["policy_error"]) > 0 and len(bh["policy_error"]) <= 160
        snap_b = bad_engine.reset("bioprint_gripper_bench", control_mode="neural_policy")
        assert snap_b["control_mode"] == "manual_baseline" and snap_b["policy_loaded"] is False
        assert len(snap_b["policy_error"]) > 0 and len(snap_b["policy_error"]) <= 160

    # 3. Valid SidecarEngine chunk-size invariance (500x1 vs 3-step chunks)
    engine = sidecar.SidecarEngine(benches_path, policies_path)
    engine.reset("diaper_soft_actuator_bench", control_mode="neural_policy")
    snap_one = engine.step(
        "diaper_soft_actuator_bench",
        12.0,
        command_position_mm=90.0,
        substeps=500,
        control_mode="neural_policy",
        pad_compliance=1.0,
        actuator_speed=0.8,
    )
    engine.reset("diaper_soft_actuator_bench", control_mode="neural_policy")
    rem = 500
    snap_chunked: dict[str, Any] = {}
    while rem > 0:
        chunk = min(3, rem)
        snap_chunked = engine.step(
            "diaper_soft_actuator_bench",
            12.0,
            command_position_mm=90.0,
            substeps=chunk,
            control_mode=None,  # Omitted/None preserves neural_policy set by reset!
            pad_compliance=1.0,
            actuator_speed=0.8,
        )
        rem -= chunk
    assert abs(float(snap_one["peak_force_n"]) - float(snap_chunked["peak_force_n"])) <= 1e-4, (
        f"chunk invariance drift: {snap_one['peak_force_n']} vs {snap_chunked['peak_force_n']}"
    )

    # 4. Live ephemeral SidecarHTTPServer endpoint & security verification
    server = sidecar.SidecarHTTPServer("127.0.0.1", 0, engine)
    port = int(server.server_address[1])
    t = threading.Thread(target=server.serve_forever, daemon=True)
    t.start()
    base = f"http://127.0.0.1:{port}"
    try:
        st, health = _http_req(base, "/health", method="GET")
        assert st == 200 and len(health["policies_loaded"]) == 3 and health["policy_error"] == ""

        # DNS rebinding guard: non-loopback / wrong-port Host rejected 403 on GET, POST & OPTIONS
        st_host_get, _ = _http_req(base, "/health", method="GET", host=f"rebind.evil.example:{port}")
        assert st_host_get == 403
        st_host_port, _ = _http_req(base, "/health", method="GET", host=f"127.0.0.1:{port + 1}")
        assert st_host_port == 403
        st_host_post, _ = _http_req(
            base,
            "/reset",
            json.dumps({"bench_id": "bioprint_gripper_bench"}).encode(),
            host=f"rebind.evil.example:{port}",
        )
        assert st_host_post == 403
        st_opt_bad_host, _, _ = _http_req_full(
            base, "/step", method="OPTIONS", host=f"rebind.evil.example:{port}"
        )
        assert st_opt_bad_host == 403

        # Canonical CORS headers emitted ONLY for valid loopback Origin and omitted for evil Origin
        st_opt_ok, hdr_opt_ok, _ = _http_req_full(
            base, "/step", method="OPTIONS", origin="http://127.0.0.1:8700"
        )
        assert st_opt_ok == 204
        assert hdr_opt_ok.get("access-control-allow-origin") == "http://127.0.0.1:8700"
        assert hdr_opt_ok.get("vary") == "Origin"
        st_get_evil, hdr_get_evil, _ = _http_req_full(
            base, "/health", method="GET", origin="https://evil.example"
        )
        assert st_get_evil == 200
        assert "access-control-allow-origin" not in hdr_get_evil

        # /reset sets neural_policy, omitted or null control_mode on /reset and /step preserves it
        st, r1 = _http_req(
            base, "/reset", json.dumps({"bench_id": "bioprint_gripper_bench", "control_mode": "neural_policy"}).encode()
        )
        assert st == 200 and r1["control_mode"] == "neural_policy"
        st, r2 = _http_req(base, "/reset", json.dumps({"bench_id": "bioprint_gripper_bench"}).encode())
        assert st == 200 and r2["control_mode"] == "neural_policy"
        st, s_omit = _http_req(
            base,
            "/step",
            json.dumps({
                "bench_id": "bioprint_gripper_bench",
                "command_force_n": 4.0,
                "command_position_mm": 0.0,
                "substeps": 500,
                "pad_compliance": 1.0,
                "actuator_speed": 0.5,
            }).encode(),
        )
        assert st == 200 and s_omit["control_mode"] == "neural_policy" and float(s_omit["peak_force_n"]) < 5.0
        st, s_null = _http_req(
            base,
            "/step",
            json.dumps({
                "bench_id": "bioprint_gripper_bench",
                "command_force_n": 4.0,
                "substeps": 10,
                "control_mode": None,
            }).encode(),
        )
        assert st == 200 and s_null["control_mode"] == "neural_policy"

        # Origin & Content-Type guards
        st_ori, _ = _http_req(
            base, "/reset", json.dumps({"bench_id": "bioprint_gripper_bench"}).encode(), origin="https://evil.example"
        )
        assert st_ori == 403
        st_uinfo, _ = _http_req(
            base,
            "/reset",
            json.dumps({"bench_id": "bioprint_gripper_bench"}).encode(),
            origin="http://evil.example@127.0.0.1:8700",
        )
        assert st_uinfo == 403
        st_ct, _ = _http_req(
            base, "/reset", json.dumps({"bench_id": "bioprint_gripper_bench"}).encode(), content_type="text/plain"
        )
        assert st_ct == 415

        # Malformed / deep / oversized / duplicate-key / overflow / invalid control_mode -> HTTP 400 cleanly
        deep_body = b"{" + b'"a":[' * 1000 + b"0" + b"]" * 1000 + b"}"
        assert _http_req(base, "/reset", deep_body)[0] == 400
        oversized_body = b'{"bench_id":"bioprint_gripper_bench","pad":"' + (b"x" * (sidecar.MAX_BODY_BYTES + 128)) + b'"}'
        assert _http_req(base, "/reset", oversized_body)[0] == 400
        dup_key_body = b'{"bench_id":"bioprint_gripper_bench","bench_id":"bioprint_gripper_bench"}'
        assert _http_req(base, "/reset", dup_key_body)[0] == 400
        assert _http_req(base, "/step", b'{"bench_id":"bioprint_gripper_bench","command_force_n":1e309}')[0] == 400
        big_int_body = b'{"bench_id":"bioprint_gripper_bench","command_force_n":' + (b"9" * 400) + b"}"
        assert _http_req(base, "/step", big_int_body)[0] == 400
        assert (
            _http_req(
                base, "/step", json.dumps({"bench_id": "bioprint_gripper_bench", "control_mode": "bogus"}).encode()
            )[0]
            == 400
        )

        # Extreme finite force 1e308 bounded & does NOT poison follow-up /reset + /step
        st_ext, s_ext = _http_req(
            base,
            "/step",
            json.dumps({
                "bench_id": "bioprint_gripper_bench",
                "command_force_n": 1e308,
                "substeps": 5,
                "control_mode": "manual_baseline",
            }).encode(),
        )
        assert st_ext == 200 and s_ext["all_finite"] is True
        st_r, _ = _http_req(
            base, "/reset", json.dumps({"bench_id": "bioprint_gripper_bench", "control_mode": "neural_policy"}).encode()
        )
        st_follow, s_follow = _http_req(
            base,
            "/step",
            json.dumps({"bench_id": "bioprint_gripper_bench", "command_force_n": 4.0, "substeps": 25}).encode(),
        )
        assert st_r == 200 and st_follow == 200 and s_follow["all_finite"] is True and s_follow["control_mode"] == "neural_policy"

        # Slow-dribble body read deadline test: 1 byte / 50ms against 0.25s timeout returns HTTP 408
        prev_timeout = sidecar.SidecarRequestHandler.timeout
        sidecar.SidecarRequestHandler.timeout = 0.25
        try:
            t0 = time.monotonic()
            with socket.create_connection(("127.0.0.1", port), timeout=2.0) as sock:
                slow_body = b'{"bench_id":"bioprint_gripper_bench"}'
                hdr = (
                    f"POST /reset HTTP/1.1\r\n"
                    f"Host: 127.0.0.1:{port}\r\n"
                    f"Content-Type: application/json\r\n"
                    f"Content-Length: {len(slow_body)}\r\n"
                    f"Connection: close\r\n\r\n"
                ).encode("ascii")
                sock.sendall(hdr)
                for b_idx in range(len(slow_body)):
                    try:
                        sock.sendall(slow_body[b_idx : b_idx + 1])
                    except OSError:
                        break
                    time.sleep(0.05)
                    if time.monotonic() - t0 > 0.6:
                        break
                resp_raw = b""
                while True:
                    try:
                        part = sock.recv(4096)
                    except OSError:
                        break
                    if not part:
                        break
                    resp_raw += part
            elapsed = time.monotonic() - t0
            assert b"408" in resp_raw.splitlines()[0], f"expected HTTP 408 on slow dribble, got {resp_raw[:120]!r}"
            assert elapsed < 1.5, f"slow dribble deadline took too long: {elapsed:.2f}s"
        finally:
            sidecar.SidecarRequestHandler.timeout = prev_timeout
    finally:
        server.shutdown()
        server.server_close()

    print("OK (mujoco-4.1.0 sidecar): all runtime, chunk-invariance, and HTTP security tests passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(run_sidecar_tests())
