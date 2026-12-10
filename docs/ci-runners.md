# CI runners — the two self-hosted boxes, and what a queued job means

This repo's CI runs only on self-hosted runners (hosted Actions are ruled out: they bill). Two are
registered for `waynegault/ubuntu-console`, one per box:

| Runner | Host | Labels | Service |
|---|---|---|---|
| `wsl-console-x64` | **Dell XPS15-9520** (`x86_64`) | `self-hosted,Linux,X64,wsl-console` | on that box |
| `wsl-console-arm64` | ASUS ProArt P16 (`aarch64`) | `self-hosted,Linux,wsl-console,ARM64` | `github-actions-runner-ubuntu-console.service` (user) |

The `boxes` job derives the arm matrix from `config/hosts.d` via `tools/ci-boxes.sh`
(`TAC_HOST_CI_BOX`), and `Behavioral BATS` then runs one arm per box on
`[self-hosted, wsl-console, <matrix.box>]`.

## A queued run usually means a job that can never start

An arm whose labels no **online** runner carries does not fail — GitHub **queues** it, and the run
cannot conclude while it sits there. Measured 2026-12-09: three consecutive push runs read
`queued` for up to 1 h 57 m while every job except `Behavioral BATS (unit + integration) (ARM64)`
had completed green; the ARM64 registration existed but no process served it.

Diagnose in this order — the run-level status describes no population:

```bash
# 1. the job, not the run
gh run view <run-id> --json status,jobs \
  --jq '.jobs[] | [.name, .status, (.conclusion // "-")] | @tsv'

# 2. the registry: which runner carries the labels that job asks for
gh api repos/waynegault/ubuntu-console/actions/runners \
  --jq '.runners[] | [.id, .name, .status, .busy, ([.labels[].name] | join(","))] | @tsv'

# 3. the box itself — a listener AND a worker process
ps -eo pid,etime,args | grep -E 'Runner\.(Listener|Worker)' | grep -v grep
systemctl --user status github-actions-runner-ubuntu-console.service
```

`busy` in the registry with the arm still reading `queued` is a lagging API, not a stuck job —
step 3 shows a `Runner.Worker` if it is really executing.

## Installing (or replacing) the ARM64 runner on the ASUS box

Runs as `wayne`, no root. Registration tokens are single-use and expire in an hour.

```bash
# 1. free the name first — GitHub has no rename API (PATCH answers 404); a name can only be
#    re-used after its registration is deleted
gh api repos/waynegault/ubuntu-console/actions/runners   # find the id
gh api -X DELETE /repos/waynegault/ubuntu-console/actions/runners/<id>

# 2. download the pinned release and verify it against the release notes' published checksum
mkdir -p /home/wayne/actions-runner-ubuntu-console
cd /home/wayne/actions-runner-ubuntu-console
gh release download v2.338.2 --repo actions/runner \
  --pattern 'actions-runner-linux-arm64-2.338.2.tar.gz' --dir .
gh release view v2.338.2 --repo actions/runner --json body --jq .body | grep -A1 'linux-arm64-2.338.2'
sha256sum actions-runner-linux-arm64-2.338.2.tar.gz     # must equal the value above

# 3. configure
tar xzf actions-runner-linux-arm64-2.338.2.tar.gz
TOKEN=$(gh api -X POST /repos/waynegault/ubuntu-console/actions/runners/registration-token --jq .token)
./config.sh --unattended --url https://github.com/waynegault/ubuntu-console \
  --token "$TOKEN" --name wsl-console-arm64 --labels wsl-console,ARM64 --work _work
```

`self-hosted` and `Linux` are applied automatically; `wsl-console,ARM64` are the ones the workflow
matrix asks for.

## The unit, and the one setting that decides whether it survives

`~/.config/systemd/user/github-actions-runner-ubuntu-console.service`:

```ini
[Unit]
Description=GitHub Actions runner (wsl-console-arm64, ubuntu-console)
After=network-online.target

[Service]
Type=simple
WorkingDirectory=/home/wayne/actions-runner-ubuntu-console
Environment=PATH=/home/wayne/.local/bin:/home/wayne/.local/share/uv/python/current/bin:/usr/local/bin:/usr/bin:/bin
ExecStart=/home/wayne/actions-runner-ubuntu-console/run.sh
Restart=always
RestartSec=10
KillMode=process
KillSignal=SIGTERM

[Install]
WantedBy=default.target
```

```bash
systemctl --user daemon-reload
systemctl --user enable --now github-actions-runner-ubuntu-console.service
loginctl show-user wayne --property=Linger    # must read Linger=yes
```

**`Linger=yes` is not optional.** A user unit without linger stops at logout, and the runner then
reads `offline` with jobs queued behind it — the same silent failure as an unregistered box, with
no error anywhere.

## Verify, do not assume

1. `gh api …/actions/runners` — the entry reads `online` with the expected labels.
2. `systemctl --user is-active` and `is-enabled` — `active` / `enabled`.
3. `loginctl show-user wayne --property=Linger` — `yes`.
4. The queued arm from before starts: its job status moves off `queued` and a `Runner.Worker`
   process appears on the box.

Adding or retiring a box stays a `config/hosts.d` edit plus a runner registration — never a
hand-written label list in the workflow, because a literal cannot notice that a box's runner is gone.
