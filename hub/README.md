# Living Settlement Hub

The **Living Settlement Hub** (`hub/settlement_hub.py`) is a local, self-hosted companion server for `living-settlement-sim`. It serves the exported Godot 4.7.2 WebAssembly simulator (`dist/web/`) with Cross-Origin Isolation headers (`COOP`/`COEP`), keeps isolated git worktrees synchronized across companion repositories in your workspace, runs allowlisted repository checks/actions, serves per-repository web UIs or owner-only browser terminals inside in-game `[F]` lab workbenches, and stores versioned settlement saves in SQLite.

> **Project Framing & Provenance Notice**
> - This hub is part of a **personal hobby and learning project** developed with **AI-assisted coding and verification**.
> - Agent-run test runs, hub actions, recorded worktree telemetry artifacts (`settlement-sim/runs/...`, `settlement-sim/sessions/...`, `experiments/settlement_artifacts/...`), and curated contribution bundles (`experiments/settlement_runs/...`) are distinct from work personally reviewed or merged by the repository owner.

## Quickstart

Export the web bundle once (if `dist/web/` does not exist yet), then launch the hub with `uv` (PEP 723 metadata automatically provisions `aiohttp`):

```bash
# Optional: export dist/web/ if not already built
bash tools/export_all.sh --target web

# Launch the hub bound to 127.0.0.1:8700 and open the browser
uv run hub/settlement_hub.py --workspace .. --open
```

If you are inside a directory with an unrelated `pyproject.toml`, pass `--no-project`:

```bash
uv run --no-project hub/settlement_hub.py --workspace .. --open
```

On startup, the hub prints the path to `owner.token` (never the raw token value) and begins serving the simulator at `http://127.0.0.1:8700/`.

## Windows Native Launchers & Task Scheduler

Windows 10/11 users (PowerShell 5.1 or PowerShell 7+) can launch the Local Settlement Hub directly without typing `uv` flags:

```powershell
# Interactive launch bound strictly to owner-only loopback (127.0.0.1:8700) and open browser
.\hub\start-hub.ps1

# Preview resolved runner, owner.token path, and exact command without starting
.\hub\start-hub.ps1 -DryRun

# Optional overrides (LAN, spectators, and git push are all OFF by default)
.\hub\start-hub.ps1 -Port 8750 -NoBrowser
.\hub\start-hub.ps1 -Workspace "D:\dev\projects" -DataDir "D:\hub-data"
```

- **Double-Click Launcher (`hub/start-hub.bat`):** Wraps `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start-hub.ps1" %*`, preserving exit codes and pausing only on non-zero failure when opened interactively.
- **Runner Resolution Order:** `uv` (`uv run --no-project`), then `.venv\Scripts\python.exe`, then real `python` (skipping the `Microsoft\WindowsApps\python.exe` Store stub), then `py -3`.
- **Owner Token Location on Windows:** The launcher prints the expected path `%APPDATA%\living-settlement-hub\owner.token` (or `<DataDir>\owner.token` / `%SETTLEMENT_HUB_DATA_DIR%\owner.token`) and **never reads or prints token contents**. Retrieve your token locally in PowerShell with:
  ```powershell
  Get-Content "$env:APPDATA\living-settlement-hub\owner.token"
  ```
- **Per-User Background Autostart (`hub/install-task-scheduler.ps1`):** Registers a per-user `AtLogOn` Windows Task Scheduler entry (`LivingSettlementHub`, `RunLevel Limited`, no administrator elevation required) running `start-hub.ps1 -NoBrowser` on `127.0.0.1:8700`:
  ```powershell
  # Preview scheduled task configuration without modifying Task Scheduler
  .\hub\install-task-scheduler.ps1 -DryRun

  # Install per-user logon task (loopback-only)
  .\hub\install-task-scheduler.ps1

  # Remove scheduled task cleanly
  .\hub\install-task-scheduler.ps1 -Uninstall
  ```

## In-Game Live Repo Experiment Dispatch

When the simulator is hosted through the Local Settlement Hub and signed in as owner, four in-game lab consoles expose a **"Run Live Repo Experiment"** button (`HubClient.dispatch_lab_experiment`) wired strictly to allowlisted `argv`-only actions in `hub/registry.default.json` (executed inside isolated `settlement-sim/live` worktrees without modifying your active checkouts):

| In-Game Lab Drawer | `lab_key` | Companion Repository | Allowlisted Action |
| :--- | :--- | :--- | :--- |
| Bioprinting Workbench | `bioprinting` | `bioprinting-workbench` | `check_readiness` |
| Regen / Anagen Lab | `regen` | `regen-workbench` | `compare_progress` |
| Hydroponic Grow Room | `grow` | `rural-florida-agriculture` | `run_tests` |
| Anthro-01 Motor Lab | `motor_lab` | `humanoid-robotics` | `run_anthro_tests` |

On static GitHub Pages (or before owner sign-in), these buttons fail closed offline (`hub_offline` or `owner_auth_required`) with zero outbound network requests and zero console or HTTP errors.

## Two-Way Artifacts, Curated Promotions, Sync Status & Opt-In `/spectator` Gallery (Milestones 9-11)

- **Owner-Only Telemetry Artifacts (`POST /api/repos/<repo_id>/artifacts` -> `experiments/settlement_artifacts/`):**
  - Authenticated owner sessions (cookie + same-origin `Origin` header, or `Authorization: Bearer <owner.token>`) can save in-game telemetry reports from Workshop Experiments (`humanoid-robotics`), Bioprinting (`bioprinting-workbench`), Regen (`regen-workbench`), and Grow Room (`rural-florida-agriculture`) directly into the target repository's isolated `settlement-sim/live` worktree under `experiments/settlement_artifacts/<filename>`.
  - Strict guardrails enforce `^[A-Za-z0-9][A-Za-z0-9._-]{0,95}\.(json|md)$` (rejecting `/`, `\`, `..`, leading `.`, and Windows reserved device names), `<= 1 MiB` UTF-8 content, valid JSON for `.json` payloads, raw-save/forbidden-flag/prototype-key/host-path hygiene checks, `O_NOFOLLOW` symlink rejection, single-file `--only` git commits on `settlement-sim/live`, and `repo.artifact_saved` WebSocket broadcasts. Your primary repository checkout is **never** modified automatically.
  - On static GitHub Pages without a local hub, `"Save Run to Live Repo"` buttons stay cleanly disabled (`hub_offline`) with zero outbound network requests.
- **Curated Multi-Repo Contribution Promotion & Sync Status (`POST /api/repos/<repo_id>/promote`, `GET /api/sync-status`, `GET /api/promotions`, `GET /api/saves`):**
  - Curated `settlement-sim/contribution/1` promotion bundles write strictly into `experiments/settlement_runs/<contribution_id>.json` on isolated `settlement-sim/live` branches, separated from raw telemetry artifacts (`experiments/settlement_artifacts/`), enforcing reserved-stem guards (`schema.*`, `example_*`, `readme`), overwrite-different `409` rejection, and repo-aware direction/domain-boundary validation across the 6 promotion-enabled companion labs (`humanoid-robotics`, `reversible-iris-color-change`, `base-editing-hub`, `bioprinting-workbench`, `anagen`, `regen-workbench`) out of 12 pinned labs tracked by `/api/sync-status`.
  - Promoted bundles are recorded in the SQLite `promotions` ledger and exposed alongside pinned-vs-live drift states (`pinned`, `dirty`, `ahead`, `behind`, `drifted`, `missing`), intake readiness, `live_anchor_count`, and `feed_error_count` via `GET /api/sync-status`, `GET /api/promotions`, `GET /api/saves`, and the Workbench **Sync & Promotion** tab.
- **Auto-Discovered Anthro-01 RL Policies (`GET /api/anthro/policies` & `GET /api/anthro/policies/<policy_id>`):**
  - Scans `humanoid-robotics` (worktree + checkout, read-only, skipping symlinks) across `robots/anthro-01/policies/*.json` and `rl/runs/**/*.json` (depth `<= 3`, `<= 32` entries, `<= 16 MiB` per file), validating `humanoid-robotics/anthro-policy/1` schema/dimensions (`1515 -> 416`), rejecting prototype-pollution keys, caching metadata by `(path, mtime_ns, size)`, and disambiguating duplicate stems with multi-segment paths and deterministic hash suffixes.
  - Served with `Cross-Origin-Resource-Policy: cross-origin` so the COOP/COEP Motor Lab can list `[Hub]` checkpoints (`Refresh Hub Policies`) alongside client-side `"Load Policy JSON..."`.
- **Opt-In Read-Only `/spectator` Research Gallery (`GET /spectator`, `GET /api/spectator/summary`):**
  - Strictly **disabled by default**: both `/spectator` and `/api/spectator/summary` return `HTTP 403` (`spectators_disabled`) unless the hub is explicitly launched with `--spectators`.
  - When enabled (`uv run hub/settlement_hub.py --workspace .. --spectators`), serves a dark Bell Labs read-only dashboard (`hub/static/spectator.html` + `hub/static/spectator.js`) with strict `Content-Security-Policy`, `X-Frame-Options: DENY`, and `X-Content-Type-Options: nosniff`, displaying sanitized repository sync status, pinned SHA & drift state, intake readiness, promotion & artifact counts, recent promoted contributions, discovered RL policy summaries, and latest save metadata with zero write controls, zero terminal links, zero host paths, and zero tokens.
  - **Exposure Note:** `--spectators` permits unauthenticated read-only access to `/spectator` and `/api/spectator/summary` on the bound interface; keep the hub on `127.0.0.1` unless you intentionally combine it with `--lan`.

## CLI Flags Reference

| Flag | Default | Description |
| :--- | :--- | :--- |
| `--workspace PATH` | `..` (parent of repo root) | Workspace directory containing sibling repositories listed in the registry. |
| `--host HOST` | `127.0.0.1` (`0.0.0.0` with `--lan`) | TCP bind address. Keep `127.0.0.1` unless LAN access is explicitly intended. |
| `--port PORT` | `8700` | Main hub TCP port (`1..65535`). Lab reverse-proxy ports are configured per repo in the registry (`8701..8717` by default). |
| `--lan` | `False` | Bind to `0.0.0.0` for LAN access and allow non-loopback `Host`/`Origin` headers (prints a security warning; off by default). |
| `--spectators` | `False` | Enable read-only `spectator.token` authentication AND unauthenticated read-only `/spectator` gallery + `/api/spectator/summary` (off by default; HTTP `403` otherwise). |
| `--push` | `False` | Permit guarded merge requests with `{"push": true}` to push to git remotes (off by default). |
| `--open` | `False` | Open `http://127.0.0.1:<port>/` in the default web browser after startup. |
| `--data-dir PATH` | OS external default | External hub data directory (overrides `SETTLEMENT_HUB_DATA_DIR` and OS defaults). |
| `--registry PATH` | `hub/registry.default.json` | Repository registry JSON mapping repo IDs, zone IDs, lab ports, feed adapters, and allowlisted actions. |
| `--web-dir PATH` | `<repo_root>/dist/web` | Exported Godot WebAssembly directory served at `/` (with automatic `/hub.js` injection on `index.html`). |
| `--watch-interval SEC` | `5.0` | Background git watcher polling interval in seconds (`> 0`). |
| `--lab-idle-timeout SEC` | `900.0` | Idle timeout in seconds before shutting down on-demand command-backed lab UI processes (`> 0`). |

## External Data Directory & Runtime Files

Hub runtime state, credentials, SQLite saves, logs, and git worktrees are stored **outside the git repository** (`0700` permissions on POSIX) and are never served by HTTP routes. Resolution order:

1. `--data-dir <path>` CLI argument
2. `SETTLEMENT_HUB_DATA_DIR` environment variable
3. Platform default:
   - **Linux / macOS:** `$XDG_DATA_HOME/living-settlement-hub` (or `~/.local/share/living-settlement-hub` if `XDG_DATA_HOME` is unset)
   - **Windows:** `%APPDATA%\living-settlement-hub` (or `~\AppData\Roaming\living-settlement-hub`)

Layout inside `<data_dir>`:

- `hub.db` -- SQLite WAL database storing versioned settlement saves (`/api/saves/<slot>`) and action run metadata.
- `owner.token` -- High-entropy owner authentication token created with mode `0600` (POSIX, `O_NOFOLLOW`).
- `spectator.token` -- Created with mode `0600` only when `--spectators` is enabled.
- `worktrees/<repo_id>/` -- Isolated git worktrees checked out on branch `settlement-sim/live`.
- `logs/hub.log` (and per-lab logs) -- Redacted operational logs (raw token values are scrubbed across loggers and tracebacks).
- `secrets.json` (optional) -- Reserved unserved private file location inside `<data_dir>`; never served over HTTP and never committed to git.

## Owner Token & Sign-In Flow

1. Start the hub and check the startup log line (`Owner token file: <data_dir>/owner.token (mode 0600)`). Read the token locally from that file:
   ```bash
   cat "${XDG_DATA_HOME:-$HOME/.local/share}/living-settlement-hub/owner.token"
   ```
2. Open `http://127.0.0.1:8700/`, walk to any lab console, and press `F` (or open the Hub panel). Paste the owner token into the inline sign-in prompt.
3. The client posts `{"token": "..."}` to `POST /api/auth/login`, which verifies the token in constant time (`hmac.compare_digest`) and sets an `HttpOnly; SameSite=Strict` session cookie (`settlement_hub_session`, 7-day TTL; `Secure` over HTTPS).
4. CLI/automation clients may alternatively pass `Authorization: Bearer <token>`. `GET /api/auth/status` reports `{authenticated, role, spectators_enabled, push_enabled}` without exposing any secret, and `POST /api/auth/logout` revokes the cookie session.

## Security Model

- **Loopback default:** Binds strictly to `127.0.0.1:8700` unless `--lan` or a non-loopback `--host` is explicitly requested. `--lan`, `--spectators`, and `--push` are all **off by default**.
- **Strict Host, Origin, and CSWSH guards:** API routes (`/api/*`), WebSockets (`/api/events`, `/term/<repo_id>/ws`), and per-lab proxy servers (`:8701..:8717`) validate `Host` (mitigating DNS rebinding), `Sec-Fetch-Site`, and `Origin`/`Referer`. Cookie-authenticated mutating requests and WebSocket upgrades require an exact same-origin `Origin` header.
- **Cross-port iframe isolation (`:8700` vs `:8701..:8717`):** Each registered lab UI is served from its dedicated hub port (`8701+`) with `Cross-Origin-Resource-Policy: cross-origin`, `Cross-Origin-Embedder-Policy: credentialless`, and rewritten CSP3 `frame-ancestors` permitting only the hub origin so the COOP/COEP Godot app can embed lab panels safely while stripping hub cookies and auth headers before forwarding upstream.
- **Read-only `--spectators` mode (off by default):** Spectators can view feeds, repo statuses, saves, discovered RL policies, the read-only `/spectator` gallery, and safe (`GET`/`HEAD`/`OPTIONS`) static lab views, but are forbidden (`403`) from running actions, saving artifacts, committing sessions, merging, starting/stopping command labs, or accessing terminals. Spectator sessions can never evict owner sessions, and `/spectator` + `/api/spectator/summary` return `403 spectators_disabled` whenever `--spectators` is not passed.
- **Allowlisted argv-only actions:** Repository actions are declared statically in `hub/registry.default.json` and executed via `asyncio.create_subprocess_exec` (`shell=False`) with typed/regex-validated parameters, a minimal environment allowlist, bounded output capture (`256 KiB` per stream), and process-group timeout termination.
- **Confined read-only file viewer (`/files/<repo_id>/...`):** Strictly confined to the repository's `settlement-sim/live` worktree (rejecting `..`, backslashes, NUL bytes, and symlink escapes), rendering HTML-escaped source previews and sandboxed raw views (`?raw=1`).
- **Bounded JSON nesting depth, file reads & WebSocket frame caps (`hub/json_guard.py`):** Every Hub JSON ingestion endpoint (`POST /api/auth/login`, `POST /api/repos/<id>/actions/<action_id>`, `POST /api/repos/<id>/commit-session`, `POST /api/repos/<id>/merge`, `POST /api/repos/<id>/artifacts` outer + inner `.json`, `POST /api/repos/<id>/promote`, `PUT /api/saves/<slot>`), registry loader (`hub/registry.py`, with a `MAX_REGISTRY_BYTES = 2 MiB` non-blocking POSIX `O_NONBLOCK` regular-file cap), live feed/policy/recent-run/session/pin parser, sync scripts (`tools/sync_companion_labs.py`, `tools/sync_humanoid_model.py`, `tools/sync_anthro_showcase.py`, `tools/sync_portfolio_data.py`), vendored xterm manifest loader (`hub/terminal.py:load_vendor_xterm_assets` reading `VENDOR_MANIFEST.json`), and `/term/<repo_id>/ws` control handler uses `loads_bounded()`, which runs an iterative pre-parse `MAX_HUB_JSON_DEPTH = 64` bracket/brace scan before calling C `_json.loads()` and rejects non-standard `NaN`/`Infinity` constants (`parse_constant=reject_json_constant`) as well as float64 overflow literals (`1e309`/`-1e309`, `parse_float=parse_finite_float`) during JSON parsing. Domain feed files (`MAX_FEED_JSON_BYTES = 4 MiB`, stat-cached `MAX_ANTHRO_POLICY_BYTES = 16 MiB` for `robots/anthro-01/policies/*.json`) and recent run/session/pin manifests (`MAX_FEED_META_BYTES = 512 KiB`, matching `commit_session()`'s serialized cap, with `MAX_FEED_META_SCAN_CANDIDATES = 256`) are read strictly as regular files with `O_NOFOLLOW`/`S_ISREG` guards and path-free error/warning logs, while feed refreshes, SQLite storage access, large JSON responses, and promotion validation/serialization run off the event loop via `asyncio.to_thread()`. REST endpoints reject depth-exceeded payloads (closed or unclosed) deterministically across Python `3.12` and `3.15+` with `HTTP 400` (`"detail": "JSON nesting depth exceeds maximum (64)"`, never raw parser/recursion tracebacks). Terminal WebSockets enforce `max_msg_size = 385 KiB` (`6 x MAX_INPUT_FRAME_BYTES + 1 KiB`, accommodating worst-case JSON escaping of a `64 KiB` control input alongside surrogate-safe `8192`-char client `term.onData` chunking, closing oversized frames with `1009`), log payload-free warnings on `WSMsgType.ERROR`, and drop depth-exceeded JSON frames with bounded, payload-free warning logs without forwarding them to PTY stdin or terminating the active shell session; the read-only `/api/events` WebSocket likewise caps incoming client frames at `16 KiB` (`1009`) and logs `WSMsgType.ERROR`.
- **Owner-only browser terminal (`/term/<repo_id>`):** Uses vendored, SHA-256-verified `@xterm/xterm` (`6.0.0`) and `@xterm/addon-fit` (`0.11.0`) under `hub/static/vendor/xterm/` (zero external CDN requests) backed by an owner-authenticated POSIX PTY. On native Windows without POSIX `pty`, the hub falls back gracefully with a notice to run under WSL2, Linux/macOS, or the dev container while keeping the read-only file viewer available.

## Git Metadata Disclosure, Worktree Sync & Cleanup

> **Important -- Git Metadata Created on First Run**
> When the hub initializes a registered repository, it creates a local branch named `settlement-sim/live` and registers an isolated git worktree under `<data_dir>/worktrees/<repo_id>` inside that repository's `.git/worktrees/` metadata.
>
> - The hub **never edits your working tree or checks out / modifies your active branches** automatically.
> - All action outputs (`settlement-sim/runs/<run_id>/...`), lab session logs (`settlement-sim/sessions/<session_id>.json`), telemetry artifacts (`experiments/settlement_artifacts/<filename>`), and curated promotion bundles (`experiments/settlement_runs/<contribution_id>.json`) are committed exclusively to `settlement-sim/live` inside the hub's isolated worktree.
> - Every `--watch-interval` seconds (default `5.0 s`), the background watcher checks your active branch `HEAD` and cleanly fast-forwards or rebases `settlement-sim/live` when safe, or marks `sync_state: "needs_attention"` (emitting `repo.needs_attention` with `reason: "rebase_conflict"`) without touching your checkout.
> - Merging `settlement-sim/live` back into your working branch happens **only** when the owner explicitly triggers guarded Merge (`POST /api/repos/<repo_id>/merge`) or merges manually with git. Guarded Merge refuses with HTTP `409` unless your user checkout is completely clean (no modified, staged, or untracked files) and merges conflict-free.

### Removing Hub Worktrees & Branches

To completely remove hub state for a single repository `<repo>` (with registry ID `<repo_id>`):

```bash
# Remove the isolated hub worktree (add --force if uncommitted scratch files remain)
git -C <repo> worktree remove <data_dir>/worktrees/<repo_id>

# Delete the local hub branch
git -C <repo> branch -D settlement-sim/live
```

Repeat for any registered repositories you initialized, then remove `<data_dir>` if you no longer need `hub.db`, logs, or tokens.

> **Do NOT run unscoped `git worktree prune` in cross-OS shared workspaces.**
> In workspaces accessed from both Windows and Linux containers, `git worktree prune` can delete valid worktree admin entries created by the other OS because those paths are not reachable from the current OS. Always remove specific worktrees with `git -C <repo> worktree remove <path>`.

### Cross-OS Path Note (Linux Container vs Windows Host)

Git stores absolute filesystem paths inside `.git/worktrees/<name>/gitdir`. Worktrees created inside a Linux dev container record Linux paths, while worktrees created on Windows record Windows paths. Run the hub consistently from one OS environment per worktree directory, or specify a separate `--data-dir` for each environment.

If a repository has unlocked stale worktree entries from another OS (such as Windows drive-letter or UNC worktrees viewed from Linux) or from a deleted checkout, the hub intentionally refuses to initialize or re-attach a worktree for that repository and sets `sync_state: "needs_attention"`. Git `2.56+` auto-maintenance (`maintenance.worktree-prune.auto`) can automatically prune unlocked stale worktrees during commit, merge, or worktree operations; as defense in depth, the hub also passes `-c maintenance.auto=false -c gc.auto=0` on every git command. To clear `needs_attention`, run the hub on the OS that owns those worktrees or lock them first with `git worktree lock <path>` (locked entries are never pruned by Git).

## 24/7 Hosting & Optional Remote Access (No Cloud Compute Required)

The hub is designed to run locally on a personal laptop or workstation with zero paid cloud infrastructure:

- **Linux (`systemd --user`):** Create `~/.config/systemd/user/living-settlement-hub.service` invoking `uv run --no-project /path/to/living-settlement-sim/hub/settlement_hub.py --workspace /path/to/workspace --host 127.0.0.1 --port 8700`, then enable with `systemctl --user enable --now living-settlement-hub.service` (and `loginctl enable-linger "$USER"` if headless persistence is desired).
- **Windows (Task Scheduler / WSL2):** Run `.\hub\install-task-scheduler.ps1` to register a per-user `AtLogOn` loopback task (`RunLevel Limited`, no admin required), or run `uv run --no-project hub/settlement_hub.py --workspace .. --host 127.0.0.1 --port 8700` inside WSL2 when full POSIX PTY terminal support is desired.
- **Container:** Run inside a dedicated Linux container with `--workspace` mounted and a persistent `--data-dir` volume.
- **Optional remote access (keep hub bound to `127.0.0.1:8700`):**
  - **Tailscale:** Use `tailscale serve` or private tailnet routing to reach your machine over an encrypted WireGuard tunnel without opening router ports.
  - **Cloudflare Tunnel:** Run `cloudflared tunnel --url http://127.0.0.1:8700` behind Cloudflare Access / authenticated HTTPS rather than exposing `--lan` to the public internet. Always protect `owner.token` and avoid enabling `--push` unless intentionally desired.

## Running Hub Tests

```bash
# Hub & sync tool lint and syntax gate (pinned ruff 0.17.8)
uv run --no-project --with ruff==0.17.8 ruff check --no-cache --select E,F,W,B --ignore E501 hub tools
python3 -B -m py_compile hub/*.py hub/tests/*.py tools/*.py

# Hub Python unit & integration tests (153 tests, including M9 artifacts/policies/spectator, M10 promotion, M11 multi-repo sync & ledger, M12 showcase sync, M13/M14 companion expansion, M15 Hub JSON depth hardening & follow-me-drone-agent pin/feed, M16 GCA pin/feed, anagen live-feed isolation, Iris stress parity & sync/registry hardening, M17 Wave 18 uniStem, shared companion_validators/_sync_common consolidation, timeout/redaction/ASCII hardening & vendor xterm loads_bounded, and Windows launchers)
uv run --no-project --with aiohttp --with pytest --with pytest-aiohttp pytest hub/tests -v

# Playwright live hub + Godot web E2E test (isolated temporary git repos including GCA and uniStem live feeds + hubLiveAnchors === 10 propagation)
node tools/verify_hub.cjs --dist dist/web
```

## Upstream Software & Credits

- **`aiohttp`** (Apache-2.0 License) -- Async HTTP, WebSocket, and reverse-proxy server runtime.
- **`@xterm/xterm` `6.0.0` & `@xterm/addon-fit` `0.11.0`** (MIT License) -- Vendored, SHA-256-pinned browser terminal UI under `hub/static/vendor/xterm/`.
- **Python 3.11+ Standard Library, SQLite, and Git** -- Core worktree orchestration, storage, and POSIX PTY support.
