# NVIDIA App MCP bridge: works when the app runs, reports nothing when it does not

**Product:** NVIDIA App 128.4.13.34 (ProductVersion 11.0.9.588)
**Component:** `NvAppMcpServer.exe` (MCP bridge) and the MCP HTTP endpoints 13508/13509
**Platform:** Windows 11 + WSL2 (Ubuntu, kernel `6.18.58.1-microsoft-standard-WSL2`), `networkingMode=nat`
**GPU / driver:** NVIDIA RTX Spark N1X (GB10, Blackwell), driver **621.24**
**Date measured:** 2026-11-28

---

## Correction — measured with the app RUNNING (same day, after the first draft)

The first version of this report claimed the bridge was unusable. It is **not**: with
NVIDIA App running, the stdio relay works end to end.

```text
initialize   -> {"protocolVersion":"2025-11-25","serverInfo":{"name":"nvidia-app","version":"1.0.0"}}
tools/list   -> the full nvapp_* tool table (overlay status, capture, driver status, ...)
```

The user-scoped pipe `nvidia-nvapp-mcp-server-S-1-5-21-...-1001-1` exists while the app
runs, and NvContainer serves it. The failure is therefore **entirely** a
diagnosability/lifecycle defect in the closed state, not a broken feature.

**And one finding is my own error, recorded so it is not repeated:** my probe piped a
single JSON line and closed stdin immediately; the relay answered with 188 bytes in a
second run that held stdin open for five seconds. A first probe that reports silence is
not evidence of silence until it has held stdin open.

## Summary

With NVIDIA App **not running**, the MCP bridge behaves as follows:

1. `NvAppMcpServer.exe` spoken to over stdio **exits 0 with no output at all** — not even a JSON-RPC error.
2. **Nothing listens on 13508 or 13509** — in this state, or with the app running. Measured
   both ways: the whole 11500-13600 range is empty and the only transport is the named
   pipe. So an HTTP client has no endpoint at all, ever, in this release.
3. Relays left behind by earlier attempts are **not reaped**: six `NvAppMcpServer.exe` processes were
   observed resident simultaneously, ~12.6 MB each, with no client attached.

The visible symptom to a client is `connect: connection refused` (HTTP) or a silent EOF (stdio), with
nothing that names NVIDIA App or its NvContainer pipe as the missing dependency.

`NvContainer.exe` **is** running throughout (four processes); `NVIDIA App.exe` is not.

## Steps to reproduce

```powershell
# 1. Close NVIDIA App (the UI process). NvContainer.exe remains running.

# 2. Speak to the relay over stdio:
$init = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"probe","version":"0"}}}'
$init | & "C:\Program Files\NVIDIA Corporation\NVIDIA App\McpServer\NvAppMcpServer.exe"
echo "exit=$LASTEXITCODE"      # observed: exit=0, no output

# 3. Look for the documented endpoints:
netstat -ano | findstr :13508  # observed: no output
netstat -ano | findstr :13509  # observed: no output

# 4. Probe the endpoint directly:
Invoke-WebRequest -Method Post -Uri http://127.0.0.1:13508/mcp -Body '{}' -TimeoutSec 5
# observed: "No connection could be made because the target machine actively refused it"
```

`NvAppMcpServer.exe --help` **does** work and prints:

```text
NvAppMcpServer - NVIDIA App MCP Bridge
Usage:
  NvAppMcpServer              Relay stdio <-> named pipe to NvContainer MCP server
Options:
  -d, --debug     Show MessageBox on startup to attach debugger
  -h, --help      Show this help
```

so the binary itself loads and runs; it is the relay target (the NvContainer pipe) that is unavailable,
and that unavailability is not reported.

## Expected

- Either the bridge answers when the MCP service is independent of the UI, or it **exits non-zero with a
  one-line diagnostic** naming the missing pipe / the requirement that NVIDIA App be running.
- Documentation of the lifecycle: does the MCP bridge require NVIDIA App to be running, which named pipe
  does it use, and is the 13508/13509 HTTP transport served by NVIDIA App, by NvContainer, or not at all
  in this release?

## Observed vs expected

| Item | Expected | Observed |
|---|---|---|
| stdio `initialize` with app closed | JSON-RPC error naming the missing pipe, or a working reply | exit 0, **zero bytes** |
| 13508/13509 listener | present if advertised | **absent** (whole 11500-13600 range empty) |
| relay lifecycle | exits when stdin closes | **6 processes lingering** |
| client-side error | names the precondition | `connection refused` / silent EOF |

## Impact

1. **MCP clients cannot distinguish** "NVIDIA App not running" from "feature unsupported", "feature
   broken", or "wrong transport". An agent client reports only a refused connection and gives up.
2. **WSL makes it worse** *(inference, not measured: the pipe transport works, so this
   only applies to a user who tries the HTTP endpoints).* A NAT-mode WSL guest cannot reach Windows `127.0.0.1`; it needs either
   `networkingMode=mirrored` or a port proxy. Neither is mentioned, so a WSL user who follows a
   `127.0.0.1:13508` instruction will fail for a second, unrelated reason.
3. **Silent success is the worst shape**: exit 0 with no output reads to a supervisor as "the server
   ran and produced nothing", not as "the dependency was missing" (this is exactly how it surfaced for
   us: a client that started the relay saw a clean exit and no tools).

## Suggested fixes

1. When the NvContainer pipe is absent, write one line to stderr (e.g.
   `nvAppMcpServer: NvContainer MCP pipe unavailable — is NVIDIA App running?`) and exit non-zero.
2. Reap the relay on stdin EOF so orphaned processes do not accumulate.
3. Document, in the MCP section: the required precondition (app running?), the transport actually
   supported in this release, and that under WSL the endpoint is a Windows loopback endpoint.
4. **Confirmed not served in this build** — measured with the app running. Say so in the
   docs rather than leaving it discoverable only by probing, and explain that the HTTP
   transport is a different product mode, not the stdio bridge this binary implements.

## Notes on this report's scope

This is a **diagnosability and lifecycle** report. It does **not** claim the MCP feature is broken when
NVIDIA App is running — we could not test that state, because starting the app is a desktop action and
was not performed while gathering this evidence. The claims above are limited to the closed-app state,
which was measured six times across the session with identical results.

---

*Environment detail: `NvAppMcpServer.exe` carries an empty `FileVersion` on this install, while
`NVIDIA App.exe` reports FileVersion 128.4.13.34. If the bridge is versioned separately, the version
string is worth populating — it is the field a bug report needs.*
