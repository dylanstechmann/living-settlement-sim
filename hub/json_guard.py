"""Shared bounded JSON parsing and nesting-depth guard for Local Settlement Hub.

Runs an iterative pre-parse bracket/brace depth scan before calling C `_json.loads()`
so deeply nested payloads (closed or unclosed) fail closed deterministically with
`JsonDepthError` across Python 3.12 and Python 3.15+ without deep C-stack recursion.
"""

from __future__ import annotations

import json
import re
from collections.abc import Callable, Iterator
from typing import Any

MAX_HUB_JSON_DEPTH = 64

# Strips JSON double-quoted string literals (possessive quantifiers avoid
# backtracking even on huge unterminated strings) and all non-delimiter characters
# in C so only structural container delimiters (`[`, `]`, `{`, `}`) remain.
_JSON_NON_STRUCT_RE = re.compile(
    r'"[^"\\]*+(?:\\.[^"\\]*+)*+(?:"|\\?$)|[^"\[\]{}]++',
    re.DOTALL,
)


class JsonDepthError(ValueError):
    """Raised when a JSON payload exceeds the allowed container nesting depth."""


def reject_json_constant(token: str) -> Any:
    """Reject non-standard JSON constants (NaN, Infinity, -Infinity)."""
    raise ValueError(f"non-standard JSON constant not allowed: {token}")


def check_raw_json_nesting_depth(text: str, max_depth: int = MAX_HUB_JSON_DEPTH) -> None:
    """Iteratively reject raw JSON text nested deeper than max_depth before parsing."""
    if max_depth < 0:
        raise ValueError("max_depth must be >= 0")
    brackets = _JSON_NON_STRUCT_RE.sub("", text)
    if len(brackets) <= max_depth:
        return
    depth = 0
    for ch in brackets:
        if ch == "[" or ch == "{":
            depth += 1
            if depth > max_depth:
                raise JsonDepthError(f"JSON nesting depth exceeds maximum ({max_depth})")
        elif depth > 0:
            depth -= 1


def check_json_nesting_depth(value: Any, max_depth: int = MAX_HUB_JSON_DEPTH) -> None:
    """Iteratively reject parsed JSON containers nested deeper than max_depth (O(depth) stack)."""
    if max_depth < 0:
        raise ValueError("max_depth must be >= 0")
    if isinstance(value, dict):
        if max_depth < 1:
            raise JsonDepthError(f"JSON nesting depth exceeds maximum ({max_depth})")
        stack: list[Iterator[Any]] = [iter(value.values())]
    elif isinstance(value, list):
        if max_depth < 1:
            raise JsonDepthError(f"JSON nesting depth exceeds maximum ({max_depth})")
        stack = [iter(value)]
    else:
        return

    while stack:
        try:
            child = next(stack[-1])
        except StopIteration:
            stack.pop()
            continue
        if isinstance(child, dict):
            if len(stack) + 1 > max_depth:
                raise JsonDepthError(f"JSON nesting depth exceeds maximum ({max_depth})")
            stack.append(iter(child.values()))
        elif isinstance(child, list):
            if len(stack) + 1 > max_depth:
                raise JsonDepthError(f"JSON nesting depth exceeds maximum ({max_depth})")
            stack.append(iter(child))


def loads_bounded(
    text: str,
    *,
    max_depth: int = MAX_HUB_JSON_DEPTH,
    object_pairs_hook: Callable[[list[tuple[str, Any]]], Any] | None = None,
) -> Any:
    """Pre-check JSON nesting depth, then parse with strict constant rejection."""
    check_raw_json_nesting_depth(text, max_depth=max_depth)
    return json.loads(
        text,
        parse_constant=reject_json_constant,
        object_pairs_hook=object_pairs_hook,
    )
