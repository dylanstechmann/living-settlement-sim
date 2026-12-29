#!/usr/bin/env python3
"""Optional zero-dependency loopback-only local LLM tool-calling bridge for desktop testing.

Security:
  Refuses to bind any host outside {'127.0.0.1', 'localhost', '::1'}.
  Rejects payloads above 65536 bytes and non-finite JSON constants (NaN/Infinity).

Endpoints:
  GET  /health
  POST /v1/chat/completions   (OpenAI-compatible chat completions returning strict tool JSON)
  POST /api/chat              (Ollama-compatible chat endpoint returning strict tool JSON)

Usage:
  python3 tools/local_llm_bridge.py --host 127.0.0.1 --port 11434
"""

from __future__ import annotations

import argparse
import json
import socket
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import urlparse

ALLOWED_LOOPBACK_HOSTS = frozenset({"127.0.0.1", "localhost", "::1"})
MAX_BODY_BYTES = 65536
DEFAULT_MODEL = "local-instruct"

VALID_TOOLS: tuple[str, ...] = (
    "get_status",
    "follow_player",
    "stay_here",
    "dock_at_workshop",
    "recharge",
    "swap_part",
    "assign_task",
    "clean_area",
    "set_priority",
    "report_lab_metrics",
)


def _reject_non_finite_json_constant(token: str) -> Any:
    raise ValueError(f"Non-finite JSON constant not permitted: {token!r}")


def validate_loopback_host(host: str) -> str:
    """Enforce strict loopback-only binding; reject 0.0.0.0, ::, LAN, or external hosts."""
    normalized = host.strip().lower()
    if normalized.startswith("[") and normalized.endswith("]"):
        normalized = normalized[1:-1]
    if normalized not in ALLOWED_LOOPBACK_HOSTS:
        raise ValueError(
            f"Refusing non-loopback bind host {host!r}. "
            f"Allowed hosts: {sorted(ALLOWED_LOOPBACK_HOSTS)}"
        )
    return normalized


def is_loopback_origin(origin: str) -> bool:
    if not origin or not isinstance(origin, str):
        return False
    for ch in origin:
        code = ord(ch)
        if code <= 32 or code >= 127 or code == 92:
            return False
    if "?" in origin or "#" in origin:
        return False
    try:
        parsed = urlparse(origin)
        port = parsed.port
    except ValueError:
        return False
    if parsed.scheme not in ("http", "https"):
        return False
    if parsed.username is not None or parsed.password is not None:
        return False
    if parsed.path or parsed.params or parsed.query or parsed.fragment:
        return False
    netloc = parsed.netloc
    if not netloc or "@" in netloc or netloc.endswith(":"):
        return False
    if netloc.startswith("["):
        close_idx = netloc.find("]")
        if close_idx < 0:
            return False
        after = netloc[close_idx + 1 :]
        if after:
            if not after.startswith(":") or not after[1:].isdigit():
                return False
    elif ":" in netloc:
        host_part, _sep, port_part = netloc.partition(":")
        if not host_part or not port_part.isdigit():
            return False
    if port is not None and not (1 <= port <= 65535):
        return False
    hostname = (parsed.hostname or "").strip().lower()
    return hostname in ALLOWED_LOOPBACK_HOSTS


def _sanitize_ascii(raw: str, max_len: int = 80) -> str:
    chars: list[str] = []
    prev_space = False
    for ch in raw[: max_len * 4]:
        code = ord(ch)
        if code in (9, 10, 13, 32):
            if not prev_space and chars:
                chars.append(" ")
                prev_space = True
        elif 32 < code <= 126:
            chars.append(ch)
            prev_space = False
        if len(chars) >= max_len:
            break
    return "".join(chars).strip()


def _extract_zone(q: str, fallback_zone: str) -> str:
    if "grow" in q or "hydro" in q:
        return "grow_room"
    if "kitchen" in q:
        return "kitchen"
    if "drone" in q or "printer" in q:
        return "drone_lab"
    if "workshop" in q:
        return "robot_workshop"
    if "bioprint" in q:
        return "bioprinting_lab"
    if "regen" in q:
        return "regen_lab"
    if "bio" in q or "womb" in q or "diaper" in q:
        return "bio_wing"
    if "utility" in q:
        return "utility_core"
    if "atrium" in q:
        return "central_atrium"
    if "satellite" in q or "comms" in q:
        return "satellite_desk"
    if "surface" in q or "yard" in q:
        return "surface_yard"
    if "animal" in q or "animal_pen" in q:
        return "animal_pen"
    if "sports" in q or "court" in q or "soccer" in q or "tennis" in q:
        return "sports_court"
    if "gym" in q or "barbell" in q:
        return "gym_rack"
    return fallback_zone


def route_user_text_to_intent(user_text: str) -> dict[str, Any]:
    """Deterministically maps natural user text into a strictly validated robot tool JSON."""
    q = user_text.strip().lower()
    if not q:
        return {"tool_called": "get_status", "tool_args": {}, "reply_override": ""}

    is_query = any(
        tok in q
        for tok in (
            "progress",
            "report",
            "metric",
            "how is",
            "how's",
            "how many",
            "how much",
            "what is",
            "what's",
            "status",
            "health",
            "forecast",
            "check",
            "summary",
            "telemetry",
        )
    )
    is_lab_action = any(
        tok in q
        for tok in (
            "clean",
            "scrub",
            "sanitize",
            "wash",
            "repair",
            "fix",
            "maint",
            "calibrat",
        )
    )

    if is_query and any(
        tok in q for tok in ("mujoco", "soft contact", "soft-contact", "gripper", "fixture")
    ):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "soft_contact"},
            "reply_override": "",
        }
    if is_query and any(tok in q for tok in ("bioprint", "construct", "viability", "steril")):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "bioprinting"},
            "reply_override": "",
        }
    if is_query and any(
        tok in q
        for tok in ("regen", "virtual cell", "virtual-cell", "incubator", "assay", "longevity", "adapter")
    ):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "regen"},
            "reply_override": "",
        }
    if (is_query and any(tok in q for tok in ("womb", "failover", "perfusate"))) or (
        "artificial womb" in q and not is_lab_action
    ):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "womb"},
            "reply_override": "",
        }
    if (is_query and ("diaper" in q or "care bench" in q)) or (
        "diaper machine" in q and not is_lab_action
    ):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "diaper"},
            "reply_override": "",
        }
    if is_query and any(
        tok in q for tok in ("kitchen", "galley", "meal", "fridge", "food", "spoil", "nutrition", "stamina")
    ):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "kitchen"},
            "reply_override": "",
        }
    if is_query and any(
        tok in q for tok in ("animal", "rover", "clover", "goat", "collie", "dog", "animal pen", "animal_pen")
    ):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "animals"},
            "reply_override": "",
        }
    if is_query and any(tok in q for tok in ("sports", "soccer", "tennis", "court", "score")):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "sports"},
            "reply_override": "",
        }
    if is_query and any(
        tok in q for tok in ("gym", "barbell", "weight", "lift", "fatigue", "strength", "strain")
    ):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "gym"},
            "reply_override": "",
        }
    if is_query and "recreation" in q:
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "recreation"},
            "reply_override": "",
        }
    if (
        "weather" in q
        or "forecast" in q
        or (
            is_query
            and any(
                tok in q
                for tok in (
                    "storm",
                    "heatwave",
                    "squall",
                    "rainfall",
                    "raining",
                    " rain",
                    "dust storm",
                    "eclipse",
                    "radiation",
                )
            )
        )
    ):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "weather"},
            "reply_override": "",
        }
    if is_query and "bench" in q:
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "soft_contact"},
            "reply_override": "",
        }
    if is_query and any(
        tok in q
        for tok in (
            "o2",
            "oxygen",
            "sabatier",
            "pyrolysis",
            "ppa",
            "bosch",
            "fission",
            "reactor",
            "scram",
            "radiator",
            "airlock",
            "shelter",
            "cabin pressure",
            "eclss",
            "biome",
            "lunar",
            "moon",
            "mars",
            "martian",
            "orbital",
        )
    ):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "eclss"},
            "reply_override": "",
        }
    if is_query and "bioprint" not in q and any(tok in q for tok in ("drone", "print", "fab", "spc")):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "drone_fab"},
            "reply_override": "",
        }
    if is_query and any(tok in q for tok in ("grow", "crop", "hydro", "plant", "grime")):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "hydro"},
            "reply_override": "",
        }
    if is_query and any(tok in q for tok in ("power", "solar", "water", "cistern", "grid")):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "power_water"},
            "reply_override": "",
        }
    if is_query and any(tok in q for tok in ("budget", "cash", "money", "economy", "research", "autonomy")):
        return {
            "tool_called": "report_lab_metrics",
            "tool_args": {"lab": "economy"},
            "reply_override": "",
        }
    if is_query and any(tok in q for tok in ("battery", "charge", "temp", "wear", "status")):
        return {"tool_called": "get_status", "tool_args": {}, "reply_override": ""}

    if "follow" in q or "come with" in q:
        return {"tool_called": "follow_player", "tool_args": {}, "reply_override": ""}
    if (
        "stay" in q
        or q == "stop"
        or q.startswith("stop ")
        or "hold position" in q
        or "wait here" in q
        or q == "idle"
    ):
        return {"tool_called": "stay_here", "tool_args": {}, "reply_override": ""}
    if "recharge" in q or "charge" in q:
        return {
            "tool_called": "recharge",
            "tool_args": {"target_zone": "robot_workshop"},
            "reply_override": "",
        }
    if "dock" in q or "workshop" in q:
        return {
            "tool_called": "dock_at_workshop",
            "tool_args": {"target_zone": "robot_workshop"},
            "reply_override": "",
        }
    if any(tok in q for tok in ("clean", "scrub", "sanitize", "wash")):
        return {
            "tool_called": "clean_area",
            "tool_args": {"target_zone": _extract_zone(q, "grow_room")},
            "reply_override": "",
        }
    if any(tok in q for tok in ("maint", "repair", "fix", "calibrat")):
        return {
            "tool_called": "assign_task",
            "tool_args": {
                "task_type": "maintenance",
                "target_zone": _extract_zone(q, "utility_core"),
            },
            "reply_override": "",
        }
    if any(tok in q for tok in ("tend", "grow room", "grow_room", "crop", "hydro")):
        return {
            "tool_called": "assign_task",
            "tool_args": {"task_type": "grow_room_tending", "target_zone": "grow_room"},
            "reply_override": "",
        }
    if any(tok in q for tok in ("drone", "fabricat", "3d print")):
        return {
            "tool_called": "assign_task",
            "tool_args": {"task_type": "drone_fabrication", "target_zone": "drone_lab"},
            "reply_override": "",
        }
    if "bioprint" in q:
        return {
            "tool_called": "assign_task",
            "tool_args": {"task_type": "bioprinting_assist", "target_zone": "bioprinting_lab"},
            "reply_override": "",
        }
    if any(tok in q for tok in ("regen", "longevity", "bio lab", "bio_wing")):
        return {
            "tool_called": "assign_task",
            "tool_args": {"task_type": "regen_lab_assist", "target_zone": "regen_lab"},
            "reply_override": "",
        }
    if any(tok in q for tok in ("kitchen", "cook", "meal", "food")):
        return {
            "tool_called": "assign_task",
            "tool_args": {"task_type": "kitchen_prep", "target_zone": "kitchen"},
            "reply_override": "",
        }
    if any(tok in q for tok in ("animal", "dog", "pen")):
        return {
            "tool_called": "assign_task",
            "tool_args": {"task_type": "animal_training", "target_zone": "animal_pen"},
            "reply_override": "",
        }
    if any(tok in q for tok in ("soccer", "tennis", "sport")):
        return {
            "tool_called": "assign_task",
            "tool_args": {"task_type": "sports_soccer_tennis", "target_zone": "sports_court"},
            "reply_override": "",
        }
    if any(tok in q for tok in ("weight", "lift", "gym", "barbell")):
        return {
            "tool_called": "assign_task",
            "tool_args": {"task_type": "weightlifting", "target_zone": "gym_rack"},
            "reply_override": "",
        }
    if "priority" in q:
        prio = "high" if "high" in q else ("low" if "low" in q else "normal")
        return {"tool_called": "set_priority", "tool_args": {"priority": prio}, "reply_override": ""}

    return {"tool_called": "get_status", "tool_args": {}, "reply_override": ""}


def extract_last_user_message(payload: dict[str, Any]) -> str:
    """Validates chat messages array and returns the latest user prompt content."""
    messages = payload.get("messages")
    if not isinstance(messages, list) or not messages:
        raise ValueError("Field 'messages' must be a non-empty list of objects")

    last_user_content: str | None = None
    for idx, item in enumerate(messages):
        if not isinstance(item, dict):
            raise ValueError(f"messages[{idx}] must be an object")
        role = item.get("role")
        content = item.get("content")
        if not isinstance(role, str) or not isinstance(content, str):
            raise ValueError(f"messages[{idx}] must contain string 'role' and 'content'")
        if role.strip().lower() == "user":
            last_user_content = content

    if last_user_content is None:
        raise ValueError("Field 'messages' must include at least one 'user' message")
    return last_user_content


class LocalLLMBridgeEngine:
    """Thread-safe deterministic local tool-calling router."""

    def __init__(self, default_model: str = DEFAULT_MODEL) -> None:
        self.default_model = _sanitize_ascii(default_model, 80) or DEFAULT_MODEL
        self._lock = threading.Lock()
        self._seq = 0

    def health(self) -> dict[str, Any]:
        return {
            "ok": True,
            "service": "living-settlement-sim-local-llm-bridge",
            "default_model": self.default_model,
            "valid_tools": list(VALID_TOOLS),
            "endpoints": ["/health", "/v1/chat/completions", "/api/chat"],
        }

    def handle_openai_chat(self, payload: dict[str, Any]) -> dict[str, Any]:
        user_text = extract_last_user_message(payload)
        model_raw = payload.get("model", self.default_model)
        if not isinstance(model_raw, str):
            raise ValueError("Field 'model' must be a string when provided")
        model = _sanitize_ascii(model_raw, 80) or self.default_model
        intent = route_user_text_to_intent(user_text)
        content_json = json.dumps(intent, ensure_ascii=True, allow_nan=False)
        with self._lock:
            self._seq += 1
            comp_id = f"chatcmpl-local-{self._seq}"
        return {
            "id": comp_id,
            "object": "chat.completion",
            "model": model,
            "choices": [
                {
                    "index": 0,
                    "message": {
                        "role": "assistant",
                        "content": content_json,
                    },
                    "finish_reason": "stop",
                }
            ],
        }

    def handle_ollama_chat(self, payload: dict[str, Any]) -> dict[str, Any]:
        user_text = extract_last_user_message(payload)
        model_raw = payload.get("model", self.default_model)
        if not isinstance(model_raw, str):
            raise ValueError("Field 'model' must be a string when provided")
        model = _sanitize_ascii(model_raw, 80) or self.default_model
        intent = route_user_text_to_intent(user_text)
        content_json = json.dumps(intent, ensure_ascii=True, allow_nan=False)
        return {
            "model": model,
            "message": {
                "role": "assistant",
                "content": content_json,
            },
            "done": True,
        }


class LocalLLMBridgeHTTPServer(ThreadingHTTPServer):
    allow_reuse_address = True

    def __init__(self, host: str, port: int, engine: LocalLLMBridgeEngine) -> None:
        safe_host = validate_loopback_host(host)
        self.address_family = socket.AF_INET6 if safe_host == "::1" else socket.AF_INET
        self.engine = engine
        super().__init__((safe_host, int(port)), LocalLLMBridgeRequestHandler)


class LocalLLMBridgeRequestHandler(BaseHTTPRequestHandler):
    server: LocalLLMBridgeHTTPServer

    def log_message(self, format: str, *args: Any) -> None:
        return

    def _write_json(self, status: int, payload: dict[str, Any]) -> None:
        body = (json.dumps(payload, ensure_ascii=True, allow_nan=False) + "\n").encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        origin = self.headers.get("Origin", "")
        if is_loopback_origin(origin):
            self.send_header("Access-Control-Allow-Origin", origin)
            self.send_header("Vary", "Origin")
        self.end_headers()
        self.wfile.write(body)

    def _read_json_body(self) -> dict[str, Any]:
        length_str = self.headers.get("Content-Length", "0")
        try:
            length = int(length_str)
        except ValueError as exc:
            raise ValueError("Invalid Content-Length header") from exc
        if length < 0 or length > MAX_BODY_BYTES:
            raise ValueError(f"Request body exceeds limit ({MAX_BODY_BYTES} bytes)")
        raw = self.rfile.read(length) if length > 0 else b"{}"
        parsed = json.loads(raw.decode("utf-8"), parse_constant=_reject_non_finite_json_constant)
        if not isinstance(parsed, dict):
            raise ValueError("JSON body must be an object")
        return parsed

    def do_OPTIONS(self) -> None:
        origin = self.headers.get("Origin", "")
        self.send_response(204)
        if is_loopback_origin(origin):
            self.send_header("Access-Control-Allow-Origin", origin)
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.send_header("Vary", "Origin")
        self.end_headers()

    def do_GET(self) -> None:
        path = urlparse(self.path).path
        if path == "/health":
            self._write_json(200, self.server.engine.health())
            return
        self._write_json(404, {"ok": False, "error": f"Unknown endpoint: {path}"})

    def do_POST(self) -> None:
        path = urlparse(self.path).path
        if path not in ("/v1/chat/completions", "/api/chat"):
            self._write_json(404, {"ok": False, "error": f"Unknown endpoint: {path}"})
            return

        try:
            payload = self._read_json_body()
            if path == "/v1/chat/completions":
                out = self.server.engine.handle_openai_chat(payload)
            else:
                out = self.server.engine.handle_ollama_chat(payload)
        except (ValueError, UnicodeDecodeError, json.JSONDecodeError) as exc:
            self._write_json(400, {"ok": False, "error": str(exc)})
            return

        self._write_json(200, out)


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Zero-dependency loopback-only OpenAI/Ollama tool-calling bridge for local desktop testing."
    )
    parser.add_argument(
        "--host",
        default="127.0.0.1",
        help="Bind host (strictly loopback-only: 127.0.0.1, localhost, or ::1).",
    )
    parser.add_argument(
        "--port",
        type=int,
        default=11434,
        help="TCP port to listen on (default: 11434).",
    )
    parser.add_argument(
        "--model",
        default=DEFAULT_MODEL,
        help="Default model name returned in responses (default: local-instruct).",
    )
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    try:
        safe_host = validate_loopback_host(args.host)
    except ValueError as exc:
        print(f"SECURITY ERROR: {exc}", file=sys.stderr)
        return 2

    engine = LocalLLMBridgeEngine(default_model=args.model)
    server = LocalLLMBridgeHTTPServer(safe_host, args.port, engine)
    bound_host, bound_port = server.server_address[:2]
    display_host = f"[{bound_host}]" if ":" in str(bound_host) else str(bound_host)
    print(
        f"living-settlement-sim local LLM bridge listening on http://{display_host}:{bound_port}",
        flush=True,
    )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
