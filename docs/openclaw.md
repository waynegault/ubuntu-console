---
title: OpenClaw Integration
description: Complete reference for OpenClaw integration — architecture, API key bridge, gateway lifecycle, logs, agent & session management, configuration, backup & restore, knowledge graph, and key paths.
---

# OpenClaw Integration

## What Is OpenClaw?

OpenClaw is a Node.js-based AI agent framework (v2026.7.2-beta.3) that runs as a
**systemd user service** on port 18789. It provides multi-agent orchestration,
session management, and tool-use capabilities. The Tactical
Profile wraps the entire OpenClaw CLI with ergonomic shell commands.

## Architecture

```text
┌─────────────────────────────────────────────────────┐
│  Windows 11 Pro                                     │
│  ┌───────────────────────────────────────────────┐  │
│  │ PowerShell 7.5.4 (pwsh.exe)                   │  │
│  │  └── Environment Variables (API keys)         │  │
│  └───────────────────────────────────────────────┘  │
│         │ pwsh.exe bridge (timeout 5s)              │
│         ▼                                           │
│  ┌───────────────────────────────────────────────┐  │
│  │ WSL2 Ubuntu 24.04                             │  │
│  │  ┌─ ~/.bashrc (thin loader) ────────────────┐  │  │
│  │  │  source tactical-console.bashrc           │  │  │
│  │  │  ┌─ tactical-console.bashrc ───────────┐  │  │  │
│  │  │  │  sources scripts/01..14-*.sh        │  │  │  │
│  │  │  │  ┌─ 09-openclaw.sh ──────────────┐  │  │  │  │
│  │  │  │  │  __bridge_windows_api_keys()  │  │  │  │  │
│  │  │  │       │                             │  │  │  │
│  │  │  │       ▼                             │  │  │  │
│  │  │  │  /dev/shm/tac_win_api_keys (cache)  │  │  │  │
│  │  │  │       │ source + systemctl set-env  │  │  │  │
│  │  │  │       ▼                             │  │  │  │
│  │  │  │  systemd user session ─────────┐   │  │  │  │
│  │  │  │       │                        │   │  │  │  │
│  │  │  │       ▼                        ▼   │  │  │  │
│  │  │  │  openclaw-gateway.service  llama   │  │  │  │
│  │  │  │  (port 18789)             (8081)   │  │  │  │
│  │  │  └────────────────────────────────────┘  │  │  │
│  │  └─────────────────────────────────────────┘  │  │
│  └───────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────┘
```

## API Key Bridge

The profile bridges API keys from the Windows User environment into WSL. This
is necessary because WSL2 does not inherit Windows environment variables by
default, but cloud LLM providers (used as fallback) need API keys.

**Security:** API key cache file permissions are validated (600 only).
Key names are validated against `^[A-Z_][A-Z0-9_]*$` before indirect expansion
to prevent command injection.

**How it works:**

1. On shell start, `__bridge_windows_api_keys --async` sources the cached values
   and forks the refresh, so the shell never waits on `pwsh.exe`. The blocking
   form (used by the once-per-boot unit and `oc-refresh-keys`) calls `pwsh.exe`
   with a 20s timeout and up to 3 attempts — a cold PowerShell start plus the
   User-env enumeration measures 3-10s, and the earlier 5s cap silently truncated
   the variable set.
2. It filters for variables whose NAME is credential-shaped: `TOKEN`,
   `API_KEY`/`API-KEY`, `PASSWORD`, a `*_KEY`/`*_SECRET` suffix, `*_CLIENT_ID`,
   or a bare `*_API` (case-insensitive).
3. Matching key-value pairs are written to `/dev/shm/tac_win_api_keys` as
   `export KEY=VALUE` lines (`chmod 600`, tmpfs — never hits disk).
4. The cache file is `source`d into the shell environment.
5. Cache TTL is 3600 seconds (1 hour). Run `oc-refresh-keys` to force refresh.
6. `oc-refresh-keys` then syncs OpenClaw SecretRefs (see below) so config
   credentials reference the refreshed environment instead of holding
   plaintext copies.

**For the OpenClaw gateway** (which runs under systemd, not as a child of the
shell), `so()` reads the cache file and injects each variable into the systemd
user session via `systemctl --user set-environment KEY=VALUE` before starting
the service.

**Only the variables the gateway actually resolves are injected** (2026-09-13):
the env-backed SecretRefs in `openclaw.json` plus those in every agent's
auth-profile store — computed by `__oc_gateway_resolved_env_names()`
(`scripts/09d-oc-agents.sh`). Pushing the *whole* bridged set put ~45 secrets
into the user-manager environment, so every user unit (`dbus`, `pipewire`, the
llama servers, …) inherited secrets it never reads, readable by any same-user
process via `/proc/<pid>/environ`. Measured effect: 45 bridged → 19 injected.
If the resolved set cannot be computed, injection falls back to the full
bridged set **with a warning** rather than starving the gateway.

**The injection is re-triggered by the resolved NAME set, not only by key values**
(2026-09-22). `__oc_sync_gateway_env_file()` used to push only when the bridged
*values* changed — a content hash of the cache — so *consuming* an existing key as
a new env-backed SecretRef, which changes no value, left it out of the manager env
permanently and read exactly like a failed import. That is how `TYPESAFE_API_KEY`
came to be bridged from Windows *and* declared as a SecretRef while still never
appearing in the manager env. The trigger is now the value hash **or** the injected
name set, and the set that was pushed is recorded in
`/dev/shm/tac_win_api_keys.resolved` beside the hash — so removing a SecretRef
stops re-injecting that name instead of leaving it in the manager env forever.

### GitHub CLI Credentials

`gh` prefers `GH_TOKEN`/`GITHUB_TOKEN` over any stored credential, and says so
itself: "Setting this avoids being prompted to authenticate and takes precedence
over previously stored credentials" (`gh help environment`). Verified from both
sides on 2026-09-23 — with the token in the environment, `gh auth token
--hostname github.com` returns it and **never** contacts
`org.freedesktop.secrets`; with the token absent, the same call activates the
Secret Service, and where no default keyring exists that creates one **behind a
password prompt**. That is what the 10:52:57 prompt was: the ChatGPT/Codex VS
Code extension's GitHub-media path runs `gh auth token --hostname github.com`
from an environment carrying no token.

The window this exposed is a caller that inherits neither a bridged shell nor the
systemd user manager, so the token is now delivered on the one surface every
caller passes through — PATH. `bin/gh` (installed to `~/.local/bin/gh`, ahead of
linuxbrew's `gh`) resolves the real binary past itself and injects the bridged
token only when the caller has neither variable. An explicit token is never
overridden; a cache that is present but unusable (mode != 600, or carrying no
token) is reported on stderr rather than passing silently; and a box with no
cache at all — CI — runs `gh` unchanged and says nothing, because no decision was
taken there. `oc-refresh-keys` additionally states the surface it produced: which
of bridge cache / systemd user env / `environment.d` carry `GH_TOKEN`, and — only
when the shim is not covering callers — whether `gh`'s `hosts.yml` holds a user
with no plaintext `oauth_token`, because that is when the credential store matters.
It reads files and the manager environment and never runs `gh`, so it cannot prompt.

**Keep a report line inside `UIWidth` (80).** `__tac_info` pads the label to the full
width but drops to a single space once `label + status` overflows, so one long status
unaligns every line around it — measured 2026-09-23 with two statuses of 150 and 122
characters. The lines here are budgeted, and the key-shadow line names only as many
keys as fit before printing a count.

Being precise about the store itself (measured 2026-09-23, answering "is the
keyring still used?"): the default collection `Default keyring` holds **zero
items** and is unlocked, so `gh` has no stored credential to find anywhere — a
token-less call activates `org.freedesktop.secrets` and then fails with `no oauth
token found for github.com`, which is what probe B reproduced. `gnome-keyring-daemon`
is still running because it owns `org.freedesktop.secrets` for anything else that
uses libsecret; the separate `gogcli` collection (April) is unrelated.

The same refresh also reports two things that would otherwise decay silently:

- **the shim itself**: that `~/.local/bin/gh` exists and that `command -v gh`
  still resolves to it. It is a symlink, so a missing or outranked one restores the
  fall-through with no cue at all.
- **a shadowed key**: a name whose value on a **derived** surface disagrees with the
  **canonical bridge value** (`Key shadowing`). The Windows user environment is the
  source; the bridge cache is this box's copy of it, and the surfaces compared are the
  static `environment.d` drop-in and the systemd **user-manager environment** — the one
  the Gateway itself inherits. Which value a consumer gets depends on what it inherits,
  and nothing else compares them. Names are printed, each with the surface that diverged;
  values are compared and dropped. A surface that exists but cannot be read is named as
  `NOT COMPARED`, never treated as agreeing. Nobody hand-edits a derived copy: the fix is
  to re-derive it from the bridge.

`oc health` additionally scans the session journal for a `gh`-requested
`org.freedesktop.secrets` activation and names it (`Token-less gh`). That is the
detection half of the one hole this cannot close: a caller that bypasses PATH by
invoking linuxbrew's `gh` by absolute path. The window is the journal's, not the
query's — the scan asks for 7 days, but the user journal held only about two and a
half hours on 2026-09-23 and the 10:52:57 line had already rotated out by 13:30 — so
the row says `in the retained journal` rather than claiming a window it cannot see.

### Re-bridging after a boot

`/dev/shm` is tmpfs: a reboot wipes the bridged credentials, and the user manager
then rebuilds its environment from the static drop-in alone. Anything the manager
starts before a human runs `oc refresh-keys` (the gateway included) therefore sees
only what that drop-in carries. `systemd/openclaw-refresh-keys.service` closes it by
running the same command once per boot:

```ini
ExecStart=%h/.local/bin/tac-exec oc refresh-keys
```

`install.sh` links and reloads units but has never enabled one, so this needs one
explicit `systemctl --user enable openclaw-refresh-keys.service`. Expect one gateway
restart at boot when the manager environment changed; that restart is the refresh's
own designed outcome, and it does not happen when the unit runs before the gateway is
up.

### SecretRef Sync

The **backing store** for API keys is the environment: a SecretRef does not
store a secret, it references an environment variable that OpenClaw resolves at
gateway activation. Two different things fill it, and they are not the same
store:

- `/dev/shm/tac_win_api_keys` — bridged from Windows and refreshed by
  `oc-refresh-keys`, which also pushes the names it resolves into the systemd
  user-manager environment. Short-lived: tmpfs, 1 h TTL.
- `~/.config/environment.d/90-openclaw.conf` — a *static* drop-in that systemd
  imports into the user manager at start. Nothing in this repo writes it, and
  `oc-refresh-keys` does not refresh it; 21 of its ~30 keys have no other
  source, so it is load-bearing — do not delete it.

Keeping keys in the environment and referencing them by name is what lets the
plaintext copies be removed from `openclaw.json`.

`oc-refresh-keys` maps a small set of config-managed credentials to env-backed
SecretRefs using the same builder `openclaw secrets configure` uses — and it does
that **before** it computes and pushes the resolved names (2026-09-22), so a ref
this run converts is injected in the same run instead of the next one:

```bash
openclaw config set <config-path> --ref-provider default --ref-source env --ref-id <ENV_VAR>
```

This writes `{"source":"env","provider":"default","id":"<ENV_VAR>"}` into the
config field (preflighted and written atomically; skipped when the env var is
absent, so an unresolved ref is never created). Current mapping (defined in
`scripts/09d-oc-agents.sh`, `__oc_apply_secret_refs`):

#### Web search plugins

| Config path | Env var |
| --- | --- |
| `plugins.entries.google.config.webSearch.apiKey` | `GEMINI_API_KEY` |
| `plugins.entries.brave.config.webSearch.apiKey` | `BRAVE_API_KEY` |
| `plugins.entries.tavily.config.webSearch.apiKey` | `TAVILY_API_KEY` |
| `plugins.entries.perplexity.config.webSearch.apiKey` | `PERPLEXITY_API_KEY` |
| `plugins.entries.xai.config.webSearch.apiKey` | `XAI_API_KEY` |
| `plugins.entries.moonshot.config.webSearch.apiKey` | `MOONSHOT_API_KEY` |
| `plugins.entries.firecrawl.config.webSearch.apiKey` | `FIRECRAWL_API_KEY` |

#### Model providers

Direct-consumption providers, plus the two auth-profile keys that ALSO carry a
`models.providers` ref: that ref is what survives the Gateway's startup sweep and
what puts the name into the manager-env push (measured 2026-10-01 — an
auth-profile `keyRef` alone does not, because the sweep's preserve set is
`collectEnvSecretRefIds(config)`).

| Config path | Env var |
| --- | --- |
| `models.providers.deepseek.apiKey` | `DEEPSEEK_API_KEY` |
| `models.providers.openai.apiKey` | `OPENAI_API_KEY` |
| `models.providers.anthropic.apiKey` | `ANTHROPIC_API_KEY` |
| `models.providers.groq.apiKey` | `GROQ_API_KEY` |
| `models.providers.moonshot.apiKey` | `MOONSHOT_API_KEY` |
| `models.providers.openrouter.apiKey` | `OPENROUTER_API_KEY` |
| `models.providers.xai.apiKey` | `XAI_API_KEY` |
| `models.providers.qwen.apiKey` | `QWEN_API_KEY` |
| `models.providers.nvidia.apiKey` | `NVIDIA_API_KEY` |
| `models.providers.fireworks.apiKey` | `FIREWORKS_API_KEY` |
| `models.providers.huggingface.apiKey` | `HUGGINGFACE_TOKEN` |
| `models.providers.qwen-token-plan.apiKey` | `QWEN_TOKEN_PLAN_API_KEY` |

`models.providers.qwen-token-plan.apiKey` names the provider id the bundled
catalog declares for that env var. The provider is declared in `openclaw.json`
and is intended for use (Wayne, 2026-10-09), though no model ref selects it yet;
the row's value is that the key survives the startup sweep and is pushed to the
manager env instead of being carried by nothing at all. Measured 2026-10-09:
`openclaw models list --provider qwen-token-plan` resolves 15 models, `Auth yes`.
`HF_TOKEN` has no row and cannot
get one here: the `huggingface` provider has exactly one `apiKey` field and it is
already bound to its alias `HUGGINGFACE_TOKEN` (the two hold *different* values,
measured 2026-10-01), so `HF_TOKEN` stays on the unplaced report.

`models.providers.inception.apiKey` is deliberately **not** mapped: `inception` is
a custom provider, and the schema refuses a patch that creates one without
`baseUrl` + `models`, so a row would only validate while that provider block
exists — and the refs are written in one validated batch, where one bad row drops
every other pending update. `INCEPTION_API_KEY` stays store-backed; the
refresh's un-mapped-credential report names it.

#### Tools

| Config path | Env var |
| --- | --- |
| `plugins.entries.firecrawl.config.webFetch.apiKey` | `FIRECRAWL_API_KEY` |
| `tools.web.search.serp.apiKey` | `SERP_API_KEY` |

The legacy `tools.web.fetch.firecrawl.*` shape is rejected by the current schema
(`tools.web.fetch: Unrecognized key: firecrawl`); `openclaw doctor --fix`
migrates it to the plugin entry above. A row the schema rejects is worse than
inert: `config patch` validates, so one bad row aborts the whole batched
SecretRef write.

#### Skill credentials

| Config path | Env var |
| --- | --- |
| `skills.entries.typesafe-ai.apiKey` | `TYPESAFE_API_KEY` |
| `skills.entries.agentmail-cli.apiKey` | `AGENTMAIL_API_KEY` |

#### Gateway and talk credentials

| Config path | Env var |
| --- | --- |
| `gateway.controlUi.github.token` | `GH_TOKEN` |
| `talk.providers.elevenlabs.apiKey` | `ELEVENLABS_API_KEY` |

`gateway.auth.token` is deliberately **absent** from this table. Since
2026-11-01 it is a store-backed SecretRef
(`{"source":"store","provider":"default","id":"OPENCLAW_GATEWAY_TOKEN"}`), and
`oc token` resolves it from the state DB; `gateway.auth.mode` is whatever the
config declares (`token` on this box). An env-backed ref here would be a
regression, not a mapping: the unit's `OPENCLAW_SERVICE_MANAGED_ENV_KEYS` no
longer carries the name, so the Gateway's startup sweep would delete the key the
ref names. `oc-refresh-keys` therefore un-imports `OPENCLAW_GATEWAY_TOKEN` — it
unsets it in its own process and no longer merges it into the bridge cache, so a
terminal that exported it before the migration cannot put it back.
`talk.providers.<provider>` is the documented shape for a speech provider
(`docs/nodes/talk*.md`), and the elevenlabs plugin's own `configSchema` has no
field of its own (`additionalProperties: false`, no properties), so that is the
only place its key can be named.

25 mappings in total. Keep this list in step with `entries` in
`scripts/09d-oc-agents.sh` (`__oc_apply_secret_refs`) — that list is the source,
and `tests/unit/15-secret-ref-paths.bats` validates every path in it against the
real config schema.

The refresh prints **one** line classifying the bridged keys, because they can be
in four different states and only two of them need attention: *injected* (an
env-backed ref exists **after** this run's write), *waiting for a consumer*
(nothing in the config references it yet, but a surface carries it — not an
error), **not injectable** (the config references it from a non-env source such
as `store`, which no env var can ever fill), and **on no surface** (bridged, but
named by no config ref and present on neither the unit's `EnvironmentFile`, the
`environment.d` drop-in nor the user-manager env — readable by nothing).

The count follows the WRITE, not the intent: `openclaw config patch` is
all-or-nothing, so a refused patch leaves every row unwritten and the line says
so (2026-11-01 — before that, a refused batch printed "24 injected" beside
"1 failed", counting rows that never landed). A refusal also prints the CLI's own
sentence under the count it explains, naming the ref it could not resolve and
why, so `1 failed` is never a number with no cause.

A non-zero exit is **not** proof that nothing was written. `config.patch`
persists the file first and only then hot-applies it; when the Gateway cannot
take the live reload (a plugin reload still waiting on retained work) it answers
`config.patch saved but deferred: …`, exits non-zero, and the batch is already on
disk. The refresh therefore re-reads the config and compares every path the patch
meant to write with the ref it should hold (2026-12-08 — before that, 10 rows
that had landed were reported `NOT applied` beside `0 injected`). Three outcomes
are reported: **persisted** (the deferred reload is named, and the env line
describes the post-write config), **partial** (the landed count plus the paths
still absent), and **absent** (the refusal report above, unchanged).

The last two are named, because each needs a decision. *Not injectable* is named
with its path and source, and the refresh never rewrites such a ref itself — a
store-backed ref may be deliberate. *On no surface* is named by variable, so an
import that exposes nothing is visible on every refresh instead of being
rediscovered as "imported from Windows but missing"; Wayne's ruling of
2026-10-01 made this a named outcome rather than a count.

`oc-refresh-keys` also pushes the bridged vars the gateway resolves into the
systemd **user manager** environment (`systemctl --user set-environment`), which
the gateway inherits, so the running gateway can resolve env-backed SecretRefs
referenced by auth profiles in each agent's SQLite store. It deliberately does
**not** rewrite `OPENCLAW_SERVICE_MANAGED_ENV_KEYS` in the unit: OpenClaw
fingerprints its own unit and aborts a repair when the bytes change (2026-09-13),
and that list is read from the process environment anyway — reconcile a drifted
list with `openclaw gateway install --force`, never by editing the unit. Nothing
here writes `~/.openclaw/gateway.systemd.env` either. If the gateway is running,
it is restarted automatically when a value actually changes.

Verify with `openclaw secrets audit --check`. Auth-profile keys stored in the
per-agent SQLite stores are migrated separately via
`openclaw secrets configure --agent <id>`.

## Gateway Lifecycle

| Command | What It Does |
| --- | --- |
| `so` | Start the OpenClaw gateway. Injects API keys into systemd, ensures Local LLM is running (auto-starts from default/first registry model when needed), then starts gateway and waits for port 18789 readiness. **Fails gracefully if OpenClaw not installed.** |
| `xo` | Stop the gateway (**stop only — does not restart**). Runs `openclaw gateway stop`, then `systemctl --user stop openclaw-gateway.service`, removes supervisor lock. When called from an AI agent context, prints a warning to use `openclaw gateway restart` instead. **Fails gracefully if OpenClaw not installed.** |
| `oc-restart` | Restart gateway (native: `openclaw gateway restart`). **Fails gracefully if OpenClaw not installed.** |
| `oc-health` | Deep probe: checks port 18789, then calls `openclaw health --json` and parses the status field. Supports `--json` and `--plain` for automation. |
| `oc-tail` | Live-tail gateway logs via `openclaw logs --follow`. |

## Logs

| Command | What It Does |
| --- | --- |
| `le` | Show last 40 lines of gateway stderr from `journalctl --user -u openclaw-gateway.service` |
| `lo` | Show last 120 lines of gateway stdout from `journalctl` |
| `lc` | Rotate and vacuum the gateway journal logs |
| `oclogs` | Open `/tmp/openclaw/openclaw.log` in VS Code |
| `ologs` | `cd` into the OpenClaw logs directory |

## Agent & Session Management

| Command | What It Does |
| --- | --- |
| `os` | List active sessions (`openclaw sessions`) |
| `oa` | List registered agents (`openclaw agents list`) |
| `ocstart` | Send an agent turn: `ocstart -m "message" [--to E.164] [--agent id]` |
| `ocstop` | Delete an agent: `ocstop --agent <id>` |

| `status` | Quick overview: `openclaw status` |
| `oc-status` | Full status: `openclaw status --all` |
| `ocstat` | Legacy alias for `oc-status` |
| `ocgs` | Deep gateway probe: `openclaw gateway status --deep` |
| `mem-index` | Reindex OpenClaw memory files |
| `oc-memory-search` | Search vector memory index |

## Configuration & Diagnostics

| Command | What It Does |
| --- | --- |
| `occonf` | Open `~/.openclaw/openclaw.json` in VS Code |
| `oc-config` | Get/set config values: `oc-config get <key>`, `oc-config set <key> <val>` |
| `oc-env` | Dump all OC and LLM environment variables in a box-drawn panel |
| `ockeys` | Show Windows API keys and their WSL visibility status |
| `ocms` | List each configured provider's endpoint, key shape and models (read from `openclaw.json`) |
| `oc-diag` | 5-point diagnostic: doctor, gateway, models, env vars, recent logs |
| `oc-doctor-local` | Validate the full local OpenClaw + llama.cpp path end-to-end. Supports `--json` and `--plain`. |
| `oc-sec` | Deep security audit: `openclaw security audit --deep` |
| `oc-docs` | Search OpenClaw docs from the terminal |
| `ocdoc-fix` | Run `openclaw doctor --fix` in a Gateway window by delegating to `bin/openclaw-doctor-fix-window.sh` (armed guard hold → verified stop → doctor → restore), run detached so doctor does not take its interactive service-config step; still puts back the unit and config doctor rewrites |
| `oc-cache-clear` | Wipe all `/dev/shm/tac_*` telemetry caches. Supports `--dry-run`. |

## Backup & Restore

| Command | What It Does |
| --- | --- |
| `oc-backup` | ZIP snapshot of OpenClaw config (`openclaw.json`, `auth.json`), `workspace/`, `agents/`, `models.conf`, `~/.bashrc` loader, `tactical-console.bashrc`, standalone scripts (`~/.local/bin/oc-*`, `llama-watchdog.sh`, `tac_hostmetrics.sh`), and systemd units. Saved to `~/.openclaw/backups/snapshot_YYYYMMDD_HHMMSS.zip`. |
| `oc-restore` | Restore from the most recent snapshot (destructive — prompts for confirmation). Validates ZIP contents, accepts config-only backups, and supports `--dry-run`. |

## Extensions & Advanced

| Command | What It Does |
| --- | --- |
| `oc-update` | Update OpenClaw CLI to latest version |
| `ocv` | Print CLI version |
| `oc-tui` | Launch the OpenClaw interactive terminal UI |
| `oc-cron` | Scheduler: `oc-cron list`, `oc-cron add`, `oc-cron runs` |
| `oc-skills` | List installed/eligible skills |
| `oc-plugins` | Plugin management: `list`, `doctor`, `enable`, `disable` |
| `oc-usage` | Token/cost stats: `oc-usage [period]` (default: 7d) |
| `oc-channels` | Channel management: `list`, `status`, `logs`, `add`, `remove` |
| `oc-browser` | Browser automation: `status`, `start`, `stop`, `open` |
| `oc-nodes` | Node management: `status`, `list`, `describe` |
| `oc-sandbox` | Sandbox management: `list`, `recreate`, `explain` |
| `wacli` | WhatsApp CLI wrapper. Automatically injects `--store ~/.openclaw/store/wacli` unless `--store` is already provided. Passes all arguments through. |
| `oc-failover` | Cloud fallback: `oc-failover on`, `off`, `status` |
| `oc-local-llm` | Bind OpenClaw's model provider to local llama.cpp |
| `oc-sync-models` | Refresh OpenClaw's hosted model catalog (`openclaw models refresh`) |
| `oc-trust-sync` | Record current `oc-llm-sync.sh` SHA256 hash as trusted |

## Knowledge Graph (`oc g` / `kgraph`)

The kgraph package (`scripts/kgraph/`) is a full knowledge graph toolchain:
interactive viewer, AST code extractor, community detection, MCP server,
and CLI tools for graph navigation.

### Interactive Viewer (`oc g`)

`oc g` (or `oc-kgraph`) launches the Cytoscape.js graph viewer. Graph data is
persisted to `~/.openclaw/kgraph.sqlite`. `~/.openclaw/kgraph.json` is an
optional read-only fallback source (served via `--store`) used only when the
memory DB and the SQLite graph DB are absent — nothing writes it. A React + AntV
G6 frontend lives in `frontend-g6/`
for development (`npm run dev` on port 5173). Both read the same persisted graph.

### CLI Mode (`kgraph`)

The `kgraph` CLI is installable as a standalone tool via `uv tool install ./scripts`
from the repo root. It exposes all features as subcommands:

| Command | Description |
| --- | --- |
| `kgraph serve` | Launch interactive viewer (same as `oc g`) |
| `kgraph html` | Write the HTML viewer (the default mode) |
| `kgraph ast --repo .` | Extract AST code concepts from a repo |
| `kgraph update --source-dir .` | Incremental rebuild (memory DB → AST → communities) |
| `kgraph import-source --source markdown --source-path <dir> --source-db <db>` | Import a memory source into the files/chunks store the graph reads |
| `kgraph watch` | Watch files and auto-rebuild |
| `kgraph report` | Generate GRAPH_REPORT.md with god nodes, communities, surprises |
| `kgraph wiring --repo .` | Analyze source-tree wiring (orphans, broken imports, weak wiring, facades) |
| `kgraph communities` | Detect communities/clusters in the graph |
| `kgraph god-nodes` | List most central nodes by composite centrality |
| `kgraph call-flow` | Generate call-flow HTML/Mermaid from AST data |
| `kgraph mcp` | Serve MCP JSON-RPC server for LLM tool-call access |
| `kgraph query --query <pattern>` | Find nodes matching a label/type |
| `kgraph path --path <src> <dst>` | Shortest path between two nodes |
| `kgraph explain --explain <node>` | Describe a node and its connections |
| `kgraph confidence` | Show edge confidence breakdown (EXTRACTED/INFERRED/AMBIGUOUS) |
| `kgraph pr-dashboard` | Generate PR dashboard correlating git history ↔ graph nodes |
| `kgraph benchmark` | Run token-reduction benchmark (graph vs raw files) |
| `kgraph audit` | Show security audit report |
| `kgraph install-hook` | Install git post-commit/post-merge hooks for auto-rebuild |
| `kgraph uninstall-hook` | Remove the git post-commit/post-merge hooks |
| `kgraph remove-source --remove-source <key>` | Remove one source document's assertions |

### Importing a Memory Source (`kgraph import-source`)

`kgraph import-source` adapts a source into the `files`/`chunks` store the graph
reader consumes; the existing co-occurrence/similarity pass then emits the
scored edges. Markdown memory is the first adapter:

```bash
kgraph import-source --source markdown --source-path ~/.openclaw/memory \
    --source-db ~/.openclaw/kgraph-memory-source.sqlite
kgraph update --import-db ~/.openclaw/kgraph-memory-source.sqlite --source-dir .
```

`--source directory --source-kind investigator-layer3` reads a document tree's
text-bearing files (`*.md`, `*.txt`, `*.html`) and skips PDF/DOCX; measured on
Layer 3: 211 chunks, 4 scored.
`--source chroma --source-path <chroma.sqlite3> --layer-values 1,2,3,5`
reads the investigator production chunk store (L1 136, L2 26,271, L3 51,885,
L5 85,045 chunks); a `mves_layer='4'` tag is synthetic fixtures, not the report.

`MemorySource` (`kgraph.source_import`) is the extension point for investigator
Layers 1–5: one `SourceRecord` per document section, with `source_kind` naming
the layer and `path` carrying the layer/case/document. `source_meta` preserves
the provenance for audit.

### Interactive Viewer Features

- **Multi-view projections:** `overview` (default), `topics`, `files`, `semantic`, `raw`
- Create, edit, delete nodes and edges with labels
- Semantic threshold control for noisy similarity edges
- Cluster nodes by attribute or label prefix
- Toggle edge/node labels
- Graph source/view metadata shown in the toolbar
- Graph data saved via `GET`/`POST` to `/graph.json`
- **Rate-limited POST** (30 req/min) — returns 429 with Retry-After

### AST Code Extraction (`kgraph ast`)

Extracts function definitions, class definitions, calls, imports, and file
dependencies from source code using tree-sitter. Supports Bash and Python.
Deterministic, zero API calls. 26+ language grammars available.

```bash
kgraph ast --repo /path/to/repo --ast-subdirs scripts --output ast-graph.json
kgraph ast --repo /path/to/repo --ast-subdirs pipeline,scripts --output ast-graph.json
kgraph confidence --graph ast-graph.json
kgraph god-nodes --graph ast-graph.json
```

`--ast-subdirs` takes one or more directories — comma- or space-separated, relative
to `--repo`. A directory that matches no source file is an error (exit 2) rather
than an empty graph, and a top-level extraction that parses nothing exits 1.

### Community Detection (`kgraph communities`)

Uses networkx (Louvain/greedy modularity) to detect semantic clusters.
Also computes degree, betweenness, and eigenvector centrality to identify
"god nodes" — the most central concepts in the graph.

### Confidence Tagging (`kgraph confidence`)

Every graph edge is tagged with one of:

- **EXTRACTED** — directly from source (AST parse, explicit DB relation)
- **INFERRED** — derived via co-occurrence or semantic similarity
- **AMBIGUOUS** — low-confidence, needs verification

### MCP Server (`kgraph mcp`)

Exposes 6 tools via JSON-RPC over HTTP (binds localhost only):

- `kgraph_query` — search nodes by pattern
- `kgraph_path` — path between two nodes, fewest-hop (`mode: "bfs"`, the default)
  or maximum-strength (`mode: "strongest"`, maximizing the product of the edges'
  `semantic_score` strengths); the result names the mode it used
- `kgraph_explain` — node description with connections, the community it belongs
  to, the source document(s) behind each connection, and `sources_overflow` when
  that list was capped (see below)
- `kgraph_community` — the community digest: one entry per community (label,
  size, central nodes, bridging nodes) when called bare, or one community's
  members, central nodes and boundary edges when given a `community_id`
- `kgraph_report` — generate current graph report
- `kgraph_stats` — basic graph statistics

All six data tools return an untrusted-content envelope:
`{"trust": "untrusted", "source": "kgraph graph (repository source + memory records)",
"notice": "<sentence>", "content": <payload>}`. The payload keeps its previous
shape under `content` (a list for `kgraph_query`, an object for the other five),
and each tool description carries the same notice so the trust value is visible
at discovery time. `list_tools` is metadata and is not wrapped; neither are
`{"error": ...}` results, which the server generates itself. The HTML viewer's
`_check_xss` is an XSS control, not an injection control, and does not cover
this consumer.

Every node and edge carries a `sources` list of source documents
(`file:<path>`, `chunk:<id>`, `memory:<uuid>`, `life:relations.json`) so a fact
can be cited and one source can be removed without discarding what other sources
still support (`kgraph remove-source --remove-source <key>`). `kgraph update` records that
lineage and caches the community digest with the graph, so
`kgraph_community` answers from stored structure rather than re-running
detection.

That list is **capped** (`MAX_SOURCES_PER_ELEMENT`, 64) to keep the array out of
the node property a fact can carry: past the cap only the first 64 keys are kept
and the true count is recorded as `sources_overflow` in the element's metadata.
`kgraph_explain` therefore adds `sources_overflow` to a connection only when its
list was actually truncated — an uncapped list carries no such key, so the key's
presence IS the claim — and the CLI rendering shows it as
`(capped: 64 of 900)`. A caller must not read a 64-key `sources` list as the whole
set without checking for it.

Clients connect to `http://127.0.0.1:8331` (configurable port).

Write requests (`kgraph_report`) are accepted **only** with
`Content-Type: application/json` — a cross-origin `Origin`, a form-encoded
body (what plain `curl -d` sends), or an oversized payload is refused, and the
written file must be a path *relative to* the reports directory
(`KG_REPORTS_DIR`, default `~/.openclaw/kgraph-reports`; absolute paths and
`..` are rejected). The read path (`GET /graph.json`) echoes CORS only for the
Vite dev frontend's origin and redacts memory text (`content`, `tags`,
`content_preview`, and content-derived `memory`/`summary` labels).

### Git Hooks (`kgraph install-hook`)

Installs post-commit and post-merge hooks that auto-rebuild the graph
when source files change. Detects changes via tree-sitter and runs
`kgraph update` automatically.

### Installation

```bash
# From repo (recommended — updates with repo)
uv tool install ./scripts

# Standalone (when published to PyPI)
uv tool install openclaw-kgraph

# With AST support (Bash + Python grammars)
uv tool install ./scripts --extra ast
```

## Key Paths

| Path | Purpose |
| --- | --- |
| `~/.openclaw/` | OpenClaw root (`$OC_ROOT`) |
| `~/.openclaw/workspace/` | Active workspace |
| `~/.openclaw/agents/` | Agent definitions |
| `~/.openclaw/logs/` | Log files |
| `~/.openclaw/backups/` | ZIP snapshots |
| `~/.openclaw/openclaw.json` | Global configuration |
| `~/.openclaw/logs/bash-errors.log` | ERR trap log |
| `~/.openclaw/maintenance_cooldowns.txt` | Cooldown timestamps |
| `scripts/completions/openclaw.bash` | Bash completions (repo-versioned, generated via `tools/sync-openclaw-completion.sh`) — the **fallback**: the CLI writes its own copy to `~/.openclaw/completions/openclaw.bash`, which `13-init.sh` prefers (measured 2026-10-11, the repo copy was three subcommands behind the installed CLI and one command ahead, so the CLI's own copy is the one a shell normally loads) |
| `~/.openclaw/.env.bridge` | Windows→WSL env bridge: regenerated and sourced by `scripts/load-vault-env.sh` (which drives `~/.local/bin/import-windows-env.sh`). Holds live keys, is **not** read by systemd, and is gitignored in the OpenClaw repo — never commit it. |
| `~/.openclaw/kgraph.json` | Optional read-only fallback graph source (`--store`); not written |
| `~/.openclaw/kgraph.sqlite` | Primary persisted SQLite store for `oc g` |
| `~/.openclaw/obsidian-vault/` | Gigabrain-exported Obsidian vault root (notes nest under `Gigabrain/`); `tools/mirror-vault.sh` copies it to `C:\Users\wayne\Obsidian\Gigabrain` |
| `~/.config/systemd/user/openclaw-gateway.service` | systemd unit file |
| `~/.openclaw/gateway.systemd.env` | Gateway `EnvironmentFile` — the service's actual env source (`OPENCLAW_SERVICE_MANAGED_ENV_KEYS` names the credentials bridged into it) |
| `~/.config/systemd/user/llama-watchdog.service` | Watchdog systemd unit |
| `~/.config/systemd/user/llama-watchdog.timer` | Watchdog timer |
| `/dev/shm/tac_win_api_keys` | Bridged API key cache (tmpfs) |
| `~/.local/bin/tac_hostmetrics.sh` | Host CPU + iGPU + NVIDIA dGPU load/engines |
| `~/.local/bin/llama-watchdog.sh` | Watchdog: auto-restart llama-server |

> **Corrected 2026-09-24.** This table previously listed
> `~/.config/systemd/user/openclaw-gateway.service.d/env-bridge.conf` as the gateway's env-bridge
> drop-in, and described `~/.openclaw/.env.bridge` as "consumed by the gateway service". Neither
> held: there is no such drop-in on the host, `git log --all -- "*env-bridge*"` in this repo is
> empty, and no systemd unit references the bridge file at all. Its real writer *and* reader is
> `scripts/load-vault-env.sh` — it regenerates the file via `~/.local/bin/import-windows-env.sh` and
> then sources it. The gateway takes its environment from `gateway.systemd.env`.

← [Back to README](../README.md)

<!-- end of file -->
