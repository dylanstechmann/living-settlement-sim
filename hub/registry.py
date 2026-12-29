"""Registry loader, strict schema validator, and path containment checks."""

from __future__ import annotations

import math
import os
import re
import stat
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from hub.json_guard import JsonDepthError, loads_bounded

REGISTRY_SCHEMA = "living-settlement-hub/registry/1"
DEFAULT_REGISTRY_PATH = Path(__file__).resolve().parent / "registry.default.json"
MAX_REGISTRY_BYTES = 2 * 1024 * 1024

REPO_ID_RE = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$")
ACTION_ID_RE = re.compile(r"^[a-z0-9_-]{1,64}$")
PARAM_NAME_RE = re.compile(r"^[a-z0-9_]{1,64}$")
ZONE_ID_RE = re.compile(r"^[a-z0-9_]{1,64}$")
PLACEHOLDER_RE = re.compile(r"\{([a-z0-9_]+)\}")
DRIVE_PREFIX_RE = re.compile(r"^[A-Za-z]:")

VALID_UI_KINDS = frozenset({"static", "command", "cli"})
VALID_PARAM_TYPES = frozenset({"string", "int", "float", "enum"})
VALID_FEED_ADAPTERS = frozenset(
    {
        "generic",
        "humanoid_robotics",
        "rural_florida_agriculture",
        "follow_me_drone_agent",
        "habitat_resource_sandbox",
        "open_construction_equipment",
        "artificial_womb_models",
        "bioprinting_workbench",
        "regen_workbench",
        "reversible_iris_color_change",
        "base_editing_hub",
        "anagen",
        "diaper_changing_machines",
        "dog_walk_potty_machines",
        "unistem_course_simulators",
        "aerial_workload_study",
        "geroscience_compound_atlas",
    }
)

# Exact zone IDs from project/sim_core/robot_fleet_sim.gd ZONE_WAYPOINTS
KNOWN_ZONE_IDS = frozenset(
    {
        "central_atrium",
        "grow_room",
        "robot_workshop",
        "drone_lab",
        "bio_wing",
        "bioprinting_lab",
        "regen_lab",
        "kitchen",
        "satellite_desk",
        "utility_core",
        "surface_shaft",
        "surface_yard",
        "animal_pen",
        "sports_court",
        "gym_rack",
        "drone_pad",
        "gig_gate",
    }
)


class RegistryError(ValueError):
    """Raised when a hub registry definition fails strict validation."""


class ActionParamError(ValueError):
    """Raised when runtime action parameters fail schema validation."""


@dataclass(frozen=True)
class ParamSpec:
    name: str
    param_type: str
    required: bool = False
    default: Any = None
    has_default: bool = False
    pattern: re.Pattern[str] | None = None
    pattern_raw: str | None = None
    max_length: int = 128
    min_value: float | int | None = None
    max_value: float | int | None = None
    enum_values: tuple[str, ...] = ()

    def to_public_dict(self) -> dict[str, Any]:
        out: dict[str, Any] = {
            "type": self.param_type,
            "required": self.required,
        }
        if self.has_default:
            out["default"] = self.default
        if self.param_type == "string":
            out["pattern"] = self.pattern_raw
            out["max_length"] = self.max_length
        elif self.param_type in ("int", "float"):
            if self.min_value is not None:
                out["min"] = self.min_value
            if self.max_value is not None:
                out["max"] = self.max_value
        elif self.param_type == "enum":
            out["values"] = list(self.enum_values)
        return out


@dataclass(frozen=True)
class ActionSpec:
    id: str
    label: str
    description: str
    argv: tuple[str, ...]
    params: dict[str, ParamSpec] = field(default_factory=dict)
    timeout_sec: float = 120.0

    def to_public_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "label": self.label,
            "description": self.description,
            "argv": list(self.argv),
            "params": {k: v.to_public_dict() for k, v in self.params.items()},
            "timeout_sec": self.timeout_sec,
        }


@dataclass(frozen=True)
class RepoUISpec:
    kind: str
    hub_port: int
    static_dir: str | None = None
    static_index: str = "index.html"
    command: tuple[str, ...] | None = None
    upstream_port: int | None = None
    health_path: str | None = None

    def to_public_dict(self) -> dict[str, Any]:
        out: dict[str, Any] = {
            "kind": self.kind,
            "hub_port": self.hub_port,
        }
        if self.kind == "static":
            out["static_dir"] = self.static_dir
            if self.static_index != "index.html":
                out["static_index"] = self.static_index
        elif self.kind == "command":
            out["command"] = list(self.command or ())
            out["upstream_port"] = self.upstream_port
            out["health_path"] = self.health_path
        return out


@dataclass(frozen=True)
class RepoEntry:
    id: str
    title: str
    rel_path: str
    zone_id: str
    description: str
    feed_adapter: str
    ui: RepoUISpec
    actions: dict[str, ActionSpec] = field(default_factory=dict)

    def to_public_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "title": self.title,
            "rel_path": self.rel_path,
            "zone_id": self.zone_id,
            "description": self.description,
            "feed_adapter": self.feed_adapter,
            "ui": self.ui.to_public_dict(),
            "actions": [a.to_public_dict() for a in self.actions.values()],
        }


@dataclass(frozen=True)
class Registry:
    schema: str
    repos: tuple[RepoEntry, ...]
    by_id: dict[str, RepoEntry]

    def get(self, repo_id: str) -> RepoEntry | None:
        return self.by_id.get(repo_id)


def _is_int_strict(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _is_number_strict(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(float(value))


def validate_relative_subpath(raw: Any, *, field_name: str, allow_dot: bool = False) -> str:
    """Validate a clean POSIX relative subpath with zero traversal or host prefixes."""
    if not isinstance(raw, str) or not raw:
        raise RegistryError(f"{field_name} must be a non-empty string")
    if "\x00" in raw or "\r" in raw or "\n" in raw:
        raise RegistryError(f"{field_name} contains forbidden control characters")
    if any(ord(ch) >= 128 for ch in raw):
        raise RegistryError(f"{field_name} must be pure ASCII")
    if raw.startswith("/") or raw.startswith("~"):
        raise RegistryError(f"{field_name} must be a relative path, got {raw!r}")
    if "\\" in raw:
        raise RegistryError(f"{field_name} must not contain backslashes: {raw!r}")
    if DRIVE_PREFIX_RE.match(raw):
        raise RegistryError(f"{field_name} must not contain a drive letter: {raw!r}")
    if allow_dot and raw == ".":
        return "."
    parts = raw.split("/")
    for part in parts:
        if not part or part == "." or part == "..":
            raise RegistryError(f"{field_name} contains invalid path segment in {raw!r}")
    return raw


def resolve_contained_path(root: Path, rel_path: str, *, allow_root: bool = False) -> Path:
    """Resolve `root / rel_path` and verify neither symlinks nor traversal escape `root`."""
    validate_relative_subpath(rel_path, field_name="path", allow_dot=allow_root)
    root_real = root.resolve()
    if rel_path == ".":
        if not allow_root:
            raise RegistryError("path cannot equal workspace root")
        return root_real

    # Walk each path segment checking symlinks eagerly so intermediate escapes are caught too.
    current = root_real
    for part in rel_path.split("/"):
        current = current / part
        if current.is_symlink() or current.exists():
            resolved = current.resolve()
            if not resolved.is_relative_to(root_real):
                raise RegistryError(f"path {rel_path!r} escapes root via symlink")
            if not allow_root and resolved == root_real:
                raise RegistryError(f"path {rel_path!r} resolves to root directory")

    final_resolved = (root_real / rel_path).resolve()
    if not final_resolved.is_relative_to(root_real):
        raise RegistryError(f"path {rel_path!r} escapes root directory")
    if not allow_root and final_resolved == root_real:
        raise RegistryError(f"path {rel_path!r} resolves to root directory")
    return final_resolved


def _validate_param_value(spec: ParamSpec, value: Any) -> Any:
    if spec.param_type == "string":
        if not isinstance(value, str):
            raise ActionParamError(f"param {spec.name!r} must be a string")
        if "\x00" in value or "\r" in value or "\n" in value:
            raise ActionParamError(f"param {spec.name!r} contains forbidden control characters")
        if len(value) > spec.max_length:
            raise ActionParamError(f"param {spec.name!r} exceeds max_length {spec.max_length}")
        if spec.pattern is None or not spec.pattern.fullmatch(value):
            raise ActionParamError(f"param {spec.name!r} does not match required pattern")
        return value

    if spec.param_type == "int":
        if not _is_int_strict(value):
            raise ActionParamError(f"param {spec.name!r} must be an integer")
        if spec.min_value is not None and value < spec.min_value:
            raise ActionParamError(f"param {spec.name!r} must be >= {spec.min_value}")
        if spec.max_value is not None and value > spec.max_value:
            raise ActionParamError(f"param {spec.name!r} must be <= {spec.max_value}")
        return int(value)

    if spec.param_type == "float":
        if not _is_number_strict(value):
            raise ActionParamError(f"param {spec.name!r} must be a finite number")
        fval = float(value)
        if spec.min_value is not None and fval < float(spec.min_value):
            raise ActionParamError(f"param {spec.name!r} must be >= {spec.min_value}")
        if spec.max_value is not None and fval > float(spec.max_value):
            raise ActionParamError(f"param {spec.name!r} must be <= {spec.max_value}")
        return fval

    if spec.param_type == "enum":
        if not isinstance(value, str) or value not in spec.enum_values:
            raise ActionParamError(f"param {spec.name!r} must be one of {list(spec.enum_values)}")
        return value

    raise ActionParamError(f"unsupported param type {spec.param_type!r}")


def _parse_param_spec(name: Any, raw: Any, *, ctx: str) -> ParamSpec:
    if not isinstance(name, str) or not PARAM_NAME_RE.fullmatch(name):
        raise RegistryError(f"{ctx}: invalid param name {name!r}")
    if not isinstance(raw, dict):
        raise RegistryError(f"{ctx}.{name}: param spec must be an object")

    ptype = raw.get("type")
    if not isinstance(ptype, str) or ptype not in VALID_PARAM_TYPES:
        raise RegistryError(f"{ctx}.{name}: invalid param type {ptype!r}")

    required = raw.get("required", False)
    if not isinstance(required, bool):
        raise RegistryError(f"{ctx}.{name}: required must be a boolean")

    has_default = "default" in raw
    default_val = raw.get("default")

    pattern_compiled: re.Pattern[str] | None = None
    pattern_raw: str | None = None
    max_length = 128
    min_value: int | float | None = None
    max_value: int | float | None = None
    enum_values: tuple[str, ...] = ()

    if ptype == "string":
        pat = raw.get("pattern")
        if not isinstance(pat, str) or not pat:
            raise RegistryError(f"{ctx}.{name}: string param requires non-empty regex 'pattern'")
        try:
            pattern_compiled = re.compile(pat)
        except re.error as exc:
            raise RegistryError(f"{ctx}.{name}: invalid regex pattern {pat!r}: {exc}") from exc
        pattern_raw = pat
        if "max_length" in raw:
            ml = raw["max_length"]
            if not _is_int_strict(ml) or ml < 1 or ml > 4096:
                raise RegistryError(f"{ctx}.{name}: max_length must be int in 1..4096")
            max_length = ml
    elif ptype == "int":
        if "min" in raw:
            if not _is_int_strict(raw["min"]):
                raise RegistryError(f"{ctx}.{name}: int 'min' must be an integer")
            min_value = int(raw["min"])
        if "max" in raw:
            if not _is_int_strict(raw["max"]):
                raise RegistryError(f"{ctx}.{name}: int 'max' must be an integer")
            max_value = int(raw["max"])
        if min_value is not None and max_value is not None and min_value > max_value:
            raise RegistryError(f"{ctx}.{name}: min ({min_value}) > max ({max_value})")
    elif ptype == "float":
        if "min" in raw:
            if not _is_number_strict(raw["min"]):
                raise RegistryError(f"{ctx}.{name}: float 'min' must be a finite number")
            min_value = float(raw["min"])
        if "max" in raw:
            if not _is_number_strict(raw["max"]):
                raise RegistryError(f"{ctx}.{name}: float 'max' must be a finite number")
            max_value = float(raw["max"])
        if min_value is not None and max_value is not None and min_value > max_value:
            raise RegistryError(f"{ctx}.{name}: min ({min_value}) > max ({max_value})")
    elif ptype == "enum":
        vals = raw.get("values")
        if not isinstance(vals, list) or not vals or not all(isinstance(v, str) and v for v in vals):
            raise RegistryError(f"{ctx}.{name}: enum param requires non-empty list of strings in 'values'")
        for v in vals:
            if "\x00" in v or "\r" in v or "\n" in v:
                raise RegistryError(f"{ctx}.{name}: enum value contains forbidden control characters")
        if len(set(vals)) != len(vals):
            raise RegistryError(f"{ctx}.{name}: enum 'values' contains duplicates")
        enum_values = tuple(vals)

    spec = ParamSpec(
        name=name,
        param_type=ptype,
        required=required,
        default=default_val,
        has_default=has_default,
        pattern=pattern_compiled,
        pattern_raw=pattern_raw,
        max_length=max_length,
        min_value=min_value,
        max_value=max_value,
        enum_values=enum_values,
    )
    if has_default:
        try:
            _validate_param_value(spec, default_val)
        except ActionParamError as exc:
            raise RegistryError(f"{ctx}.{name}: invalid default value: {exc}") from exc
    return spec


def _parse_argv_list(raw: Any, *, ctx: str) -> tuple[str, ...]:
    if not isinstance(raw, list) or len(raw) == 0:
        raise RegistryError(f"{ctx}: command/argv must be a non-empty list of strings (never a shell string)")
    result: list[str] = []
    for idx, item in enumerate(raw):
        if not isinstance(item, str):
            raise RegistryError(f"{ctx}[{idx}]: argv item must be a string")
        if idx == 0 and not item.strip():
            raise RegistryError(f"{ctx}[0]: executable name must be non-empty")
        if "\x00" in item or "\r" in item or "\n" in item:
            raise RegistryError(f"{ctx}[{idx}]: argv item contains forbidden control characters")
        result.append(item)
    return tuple(result)


def _parse_action(raw: Any, *, ctx: str) -> ActionSpec:
    if not isinstance(raw, dict):
        raise RegistryError(f"{ctx}: action entry must be an object")
    aid = raw.get("id")
    if not isinstance(aid, str) or not ACTION_ID_RE.fullmatch(aid):
        raise RegistryError(f"{ctx}: invalid action id {aid!r} (must match ^[a-z0-9_-]{{1,64}}$)")
    actx = f"{ctx}.actions[{aid}]"

    label = raw.get("label", aid)
    if not isinstance(label, str) or not label.strip():
        raise RegistryError(f"{actx}: label must be a non-empty string")
    description = raw.get("description", "")
    if not isinstance(description, str):
        raise RegistryError(f"{actx}: description must be a string")

    if "command" in raw and "argv" not in raw:
        raise RegistryError(f"{actx}: use 'argv' list of strings, not 'command'")
    argv = _parse_argv_list(raw.get("argv"), ctx=f"{actx}.argv")
    if "{" in argv[0] or "}" in argv[0]:
        raise RegistryError(f"{actx}: argv[0] executable must not contain placeholders")

    raw_params = raw.get("params", {})
    if not isinstance(raw_params, dict):
        raise RegistryError(f"{actx}: params must be an object")
    params: dict[str, ParamSpec] = {}
    for pname, pspec in raw_params.items():
        params[pname] = _parse_param_spec(pname, pspec, ctx=f"{actx}.params")

    # Ensure every {placeholder} in argv refers to a declared param and has no unescaped braces.
    for token in argv:
        stripped = PLACEHOLDER_RE.sub("", token)
        if "{" in stripped or "}" in stripped:
            raise RegistryError(f"{actx}: malformed placeholder syntax in argv token {token!r}")
        for match in PLACEHOLDER_RE.finditer(token):
            pname = match.group(1)
            if pname not in params:
                raise RegistryError(f"{actx}: argv references undeclared param {pname!r}")

    timeout_sec = raw.get("timeout_sec", 120)
    if not _is_number_strict(timeout_sec) or float(timeout_sec) < 1.0 or float(timeout_sec) > 3600.0:
        raise RegistryError(f"{actx}: timeout_sec must be a finite number in 1..3600")

    return ActionSpec(
        id=aid,
        label=label,
        description=description,
        argv=argv,
        params=params,
        timeout_sec=float(timeout_sec),
    )


def _parse_ui(raw: Any, *, ctx: str) -> RepoUISpec:
    if not isinstance(raw, dict):
        raise RegistryError(f"{ctx}.ui: must be an object")
    kind = raw.get("kind")
    if not isinstance(kind, str) or kind not in VALID_UI_KINDS:
        raise RegistryError(f"{ctx}.ui.kind: invalid kind {kind!r} (expected one of {sorted(VALID_UI_KINDS)})")

    hub_port = raw.get("hub_port")
    if not _is_int_strict(hub_port) or not (1024 <= hub_port <= 65535):
        raise RegistryError(f"{ctx}.ui.hub_port: must be an integer in 1024..65535")

    if kind == "static":
        static_dir = validate_relative_subpath(
            raw.get("static_dir"),
            field_name=f"{ctx}.ui.static_dir",
            allow_dot=True,
        )
        raw_index = raw.get("static_index")
        if raw_index is None:
            static_index = "index.html"
        else:
            static_index = validate_relative_subpath(
                raw_index,
                field_name=f"{ctx}.ui.static_index",
                allow_dot=False,
            )
            if not static_index.lower().endswith((".html", ".htm")):
                raise RegistryError(
                    f"{ctx}.ui.static_index: must be a relative .html/.htm path (got {static_index!r})"
                )
        return RepoUISpec(
            kind="static",
            hub_port=hub_port,
            static_dir=static_dir,
            static_index=static_index,
        )

    if kind == "command":
        command = _parse_argv_list(raw.get("command"), ctx=f"{ctx}.ui.command")
        upstream_port = raw.get("upstream_port")
        if not _is_int_strict(upstream_port) or not (1024 <= upstream_port <= 65535):
            raise RegistryError(f"{ctx}.ui.upstream_port: must be an integer in 1024..65535")
        health_path = raw.get("health_path", "/")
        if (
            not isinstance(health_path, str)
            or not health_path.startswith("/")
            or any(ch.isspace() for ch in health_path)
            or "\x00" in health_path
        ):
            raise RegistryError(f"{ctx}.ui.health_path: must be a URL path starting with '/'")
        return RepoUISpec(
            kind="command",
            hub_port=hub_port,
            command=command,
            upstream_port=upstream_port,
            health_path=health_path,
        )

    # kind == "cli"
    if "command" in raw and raw["command"] is not None:
        raise RegistryError(f"{ctx}.ui: kind='cli' must not specify 'command'")
    return RepoUISpec(kind="cli", hub_port=hub_port)


def bind_action_argv(action: ActionSpec, raw_params: Any) -> tuple[list[str], dict[str, Any]]:
    """Validate runtime params strictly and interpolate placeholders without shell expansion."""
    if raw_params is None:
        raw_params = {}
    if not isinstance(raw_params, dict):
        raise ActionParamError("params payload must be a JSON object")

    unknown = sorted(set(raw_params.keys()) - set(action.params.keys()))
    if unknown:
        raise ActionParamError(f"unknown action params: {unknown}")

    validated: dict[str, Any] = {}
    for pname, spec in action.params.items():
        if pname in raw_params and raw_params[pname] is not None:
            validated[pname] = _validate_param_value(spec, raw_params[pname])
        elif spec.has_default:
            validated[pname] = spec.default
        elif spec.required:
            raise ActionParamError(f"missing required param {pname!r}")
        else:
            # Optional param without default; only acceptable if not referenced in argv
            validated[pname] = None

    bound: list[str] = []
    for token in action.argv:
        def _replace(match: re.Match[str]) -> str:
            pname = match.group(1)
            val = validated.get(pname)
            if val is None:
                raise ActionParamError(f"param {pname!r} is required by argv template")
            return str(val)

        bound.append(PLACEHOLDER_RE.sub(_replace, token))
    return bound, {k: v for k, v in validated.items() if v is not None}


def validate_registry_data(data: Any, *, workspace_dir: Path | None = None) -> Registry:
    """Strictly validate raw parsed registry JSON."""
    if not isinstance(data, dict):
        raise RegistryError("registry root must be a JSON object")
    schema = data.get("schema")
    if schema != REGISTRY_SCHEMA:
        raise RegistryError(f"unsupported registry schema {schema!r} (expected {REGISTRY_SCHEMA!r})")

    raw_repos = data.get("repos")
    if not isinstance(raw_repos, list) or len(raw_repos) == 0:
        raise RegistryError("registry 'repos' must be a non-empty list")

    repos: list[RepoEntry] = []
    seen_ids: set[str] = set()
    seen_hub_ports: set[int] = set()
    seen_upstream_ports: set[int] = set()

    for idx, item in enumerate(raw_repos):
        if not isinstance(item, dict):
            raise RegistryError(f"repos[{idx}]: entry must be an object")
        rid = item.get("id")
        if not isinstance(rid, str) or not REPO_ID_RE.fullmatch(rid):
            raise RegistryError(f"repos[{idx}]: invalid repo id {rid!r}")
        if rid in seen_ids:
            raise RegistryError(f"duplicate repo id {rid!r}")
        seen_ids.add(rid)
        rctx = f"repos[{rid}]"

        title = item.get("title")
        if not isinstance(title, str) or not title.strip():
            raise RegistryError(f"{rctx}: title must be a non-empty string")

        rel_path = validate_relative_subpath(item.get("rel_path"), field_name=f"{rctx}.rel_path", allow_dot=False)
        if workspace_dir is not None:
            resolve_contained_path(workspace_dir, rel_path, allow_root=False)

        zone_id = item.get("zone_id")
        if not isinstance(zone_id, str) or not ZONE_ID_RE.fullmatch(zone_id):
            raise RegistryError(f"{rctx}: invalid zone_id {zone_id!r}")

        description = item.get("description", "")
        if not isinstance(description, str):
            raise RegistryError(f"{rctx}: description must be a string")

        feed_adapter = item.get("feed_adapter", "generic")
        if not isinstance(feed_adapter, str) or feed_adapter not in VALID_FEED_ADAPTERS:
            raise RegistryError(f"{rctx}: invalid feed_adapter {feed_adapter!r}")

        ui = _parse_ui(item.get("ui"), ctx=rctx)
        if ui.hub_port in seen_hub_ports:
            raise RegistryError(f"{rctx}: duplicate ui.hub_port {ui.hub_port}")
        seen_hub_ports.add(ui.hub_port)
        if ui.upstream_port is not None:
            if ui.upstream_port in seen_upstream_ports:
                raise RegistryError(f"{rctx}: duplicate ui.upstream_port {ui.upstream_port}")
            seen_upstream_ports.add(ui.upstream_port)

        raw_actions = item.get("actions", [])
        if not isinstance(raw_actions, list):
            raise RegistryError(f"{rctx}: actions must be a list")
        actions: dict[str, ActionSpec] = {}
        for act_raw in raw_actions:
            act = _parse_action(act_raw, ctx=rctx)
            if act.id in actions:
                raise RegistryError(f"{rctx}: duplicate action id {act.id!r}")
            actions[act.id] = act

        repos.append(
            RepoEntry(
                id=rid,
                title=title,
                rel_path=rel_path,
                zone_id=zone_id,
                description=description,
                feed_adapter=feed_adapter,
                ui=ui,
                actions=actions,
            )
        )

    collisions = seen_hub_ports & seen_upstream_ports
    if collisions:
        raise RegistryError(f"ui.upstream_port collides with ui.hub_port: {sorted(collisions)}")

    return Registry(schema=schema, repos=tuple(repos), by_id={r.id: r for r in repos})


def load_registry(path: Path | None = None, *, workspace_dir: Path | None = None) -> Registry:
    """Load and validate a registry JSON file."""
    target = path if path is not None else DEFAULT_REGISTRY_PATH
    try:
        if os.name != "nt":
            flags = os.O_RDONLY | getattr(os, "O_NONBLOCK", 0)
            fd = os.open(str(target), flags)
            try:
                fst = os.fstat(fd)
                if not stat.S_ISREG(fst.st_mode):
                    raise RegistryError(f"registry path is not a regular file: {target.name}")
                if fst.st_size > MAX_REGISTRY_BYTES:
                    raise RegistryError(f"registry file exceeds {MAX_REGISTRY_BYTES} bytes: {target.name}")
                with os.fdopen(fd, "rb") as fh:
                    fd = -1
                    raw_bytes = fh.read(MAX_REGISTRY_BYTES + 1)
            finally:
                if fd >= 0:
                    os.close(fd)
        else:
            st = target.stat()
            if not stat.S_ISREG(st.st_mode):
                raise RegistryError(f"registry path is not a regular file: {target.name}")
            if st.st_size > MAX_REGISTRY_BYTES:
                raise RegistryError(f"registry file exceeds {MAX_REGISTRY_BYTES} bytes: {target.name}")
            with target.open("rb") as fh:
                fst = os.fstat(fh.fileno())
                if not stat.S_ISREG(fst.st_mode):
                    raise RegistryError(f"registry path is not a regular file: {target.name}")
                raw_bytes = fh.read(MAX_REGISTRY_BYTES + 1)
        if len(raw_bytes) > MAX_REGISTRY_BYTES:
            raise RegistryError(f"registry file exceeds {MAX_REGISTRY_BYTES} bytes: {target.name}")
        raw_text = raw_bytes.decode("utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        raise RegistryError(f"unable to read registry file {target.name}: {exc}") from exc
    try:
        data = loads_bounded(raw_text)
    except (JsonDepthError, ValueError) as exc:
        raise RegistryError(f"invalid JSON in registry file {target.name}: {exc}") from exc
    return validate_registry_data(data, workspace_dir=workspace_dir)
