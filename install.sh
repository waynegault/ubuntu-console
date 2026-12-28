#!/usr/bin/env bash
# install.sh — Set up the Tactical Console Profile on a new machine.
# Run from the repo root: ./install.sh
# Idempotent: safe to re-run.
# AI INSTRUCTION: Increment version on significant changes.
# v1.35 (2026-12-28, drop-ins honour install-profile): a systemd/*.conf may
#   carry `# install-profile: <id>` beside its `# install-dropin:` lines and
#   is then installed only on that box — the same ownership rule units have
#   had since v1.12.  First user: llama-lane-retry-basalt-primary.conf, which
#   points the ASUS retry timer at the Basalt boot lane and would point the
#   Dell's timer at a unit that does not exist there.  Unmarked .conf files
#   stay `any`, exactly as before.
# v1.34 (2026-12-26, keeper units installed, timer not enabled): the
#   autotune-resume-keeper service+timer are linked explicitly and by
#   name, and the installer deliberately does NOT enable the timer —
#   Wayne's decision: arming the keeper is his call, not a side effect
#   of an install.  Checked on the ASUS 2026-12-26 the service was
#   linked but the timer was not, so the keeper could not even be
#   enabled by name; an existing enable is left as the operator set it.
#   VERSION reconciled to the changelog (it read 1.29 at v1.33).
# v1.33 (2026-12-16, the standby defender holds a power request): dotfiles/hold-awake.ps1 joins
#   the installed pair and both land in %LOCALAPPDATA%\qwen from one loop.  The keeper's F15 tap
#   was measured NOT to arrive from a process with no Windows input desktop (an agent shell and
#   `systemd-run --user --scope` both read RESULT=NOT DELIVERED) while it reported `nudge rc=0`,
#   and the box sat in Modern Standby for a whole autotune row.  nudge.ps1 stays installed for an
#   interactive check and now exits 1 when the tap did not land.
# v1.31 (2026-12-12, venv version metadata): deps_install normalises .venv/pyvenv.cfg to the
#   FULL interpreter version.  uv writes 3.14, and the VS Code Python extension logs
#   "Invalid version ... micro: -1" and refuses the environment, so the whole suite reads as
#   absent (measured on this box at 11:09).
# v1.32 (2026-12-14, the nudge leaves C:\models): dotfiles/nudge.ps1 now installs to
#   %LOCALAPPDATA%\qwen\nudge.ps1, resolved through Windows so no username or drive letter is
#   baked in, and C:\models can be removed.  Wayne asked what produced C:\models\nudge.ps1 and
#   said he does not want the directory to exist; it was a hand-made root folder holding this one
#   artifact.  bin/standby-keeper.sh resolves the same folder at run time.
# v1.30 (2026-12-12, restart-resume panel reveal): installs tools/vscode-extensions/qwen-autofocus into
#   ~/.vscode-server/extensions as local.qwen-autofocus-0.0.1, because the chat view can only be revealed
#   from inside the extension host - a background palette drive was measured unable to reach the editor.
#   The copy is printed, and skipped where no remote extension directory exists.
# v1.29 (2026-12-11, lane autostart follows the box profile): the installer linked
#   profile-owned lane units but never reconciled which of them are ENABLED, so a lane
#   armed by hand or on a previous profile kept autostarting beside the new primary.
#   Measured on asus-n1n-rtx-spark: llama-cuda-qwen3coder-30b-chat was still enabled and
#   took the card at login beside Qwen4, though the host conf has said since 2026-12-09
#   that it is absent from LLAMA_LANE_SPECS.  The primary lane is enabled; a lane in
#   LLAMA_LANE_SPECS or LLAMA_LANE_KEEP_UNITS keeps its own boot state; any other
#   profile-owned llama-* lane that is enabled is DISABLED by name (startable by hand).
# v1.28 (2026-12-11, dependencies are provisioned): the venv is uv-created and carries NO
#   pip, so nothing installed the Python dependencies locally.  ci.yml installs
#   .github/ci-requirements.txt and scripts/pyproject.toml declares numpy/scipy for kgraph's
#   PRIMARY centrality path; neither reached this box, so every commit logged
#   "Eigenvector centrality (numpy) failed (No module named 'numpy'); using per-component
#   fallback" and the tool used its weaker path silently (measured 2026-12-11).  deps_install
#   installs both through uv (pip as the fallback, the exact command printed when neither
#   exists) and is silent when numpy and scipy already import.
# v1.27 (2026-12-10, the lane retry is armed at install): a start whose ExecCondition
#   refuses is SKIPPED by systemd, and Restart= never fires for a skipped start — so a boot
#   that lost the card to another CUDA lane left this box's primary lane down while the
#   fleet default pointed at it.  install.sh now enables llama-lane-retry.timer, which asks
#   the same arbiter every 5 minutes (and defers while a heavy job holds the card).
# v1.26 (2026-12-10, the fleet reconcile is armed at install): linking a unit starts
#   nothing, and a lane left merely `linked` is not started at boot.  Measured three times in
#   one day on asus-n1n-rtx-spark: a reboot came up with `agents.defaults.model.primary` on
#   the hosted sweep model, the saved slot empty, and the served lane down — every recovery a
#   human typing the line `fleet-model.sh status` printed.  install.sh now ENABLES
#   fleet-model-reconcile.service beside qwen-guard-selfheal.timer, so that state corrects
#   itself at boot (and a failed enable is named, never swallowed).
# v1.25 (2026-12-09, a runner drop-in knows which box it serves): a declared USER runner
#   drop-in (`github-actions-runner*.service`) is installed only where that unit exists,
#   exactly as the `system/` runner destinations already were.  This box runs its runner as
#   a user unit, so systemd/runner-cpu-isolation.conf declares both sets and the installer
#   writes the one the installing box actually has.
# v1.24 (2026-12-09, the commit hook's Python gates get installed): tools/hooks/pre-commit
#   runs `.venv/bin/pre-commit run` over the staged .py set, but nothing installed the
#   runner — a fresh venv made the hook print "pre-commit not found — Python gates
#   skipped" and call the commit green (measured 2026-12-08 and 2026-12-09).  The venv
#   is created by uv and carries no pip, so uv installs the pin first and a pip-bearing
#   venv is the fallback; the exact command is printed when neither exists.  The hook
#   config pins the HOOK REPOS, this pins the binary that executes them.  This entry
#   also reconciles VERSION, which read 1.17 while the changelog had reached v1.23.
# v1.23 (2026-12-08, the runner drop-in is per box): systemd/runner-cpu-isolation.conf
#   declares three CI-runner destinations, and every box installed all three — on the ASUS
#   (aarch64) that produced three /etc/systemd/system/actions.runner.*.service.d/ directories
#   for runner units that do not exist there, because the X64 runners live on the Dell and this
#   box's ARM64 registrations are all offline. systemd never reads a drop-in whose unit is
#   absent, so they were three files that could only mislead (and they do: the sign that the
#   box "should" have a runner). A declared `system/actions.runner.*` destination is now
#   installed only where that unit is present; the skip is printed with the unit's name. Other
#   declared units are untouched — their own installer creates them, possibly after this one.
# v1.22 (2026-12-08, the standby defender's missing half): install dotfiles/nudge.ps1 to
#   C:\models\nudge.ps1, the path bin/standby-keeper.sh already looks for.  Measured in the
#   autotune-1 run of 2026-12-08: the box entered Modern Standby on Idle Timeout once a minute
#   from 10:36 with STANDBYIDLE at 300 s on AC, clamped the dGPU to 27% of max clock, and the
#   keeper could not have prevented it — the file did not exist, nor did its directory, so an
#   armed keeper logs `nudge rc=1` forever.  The timer is deliberately NOT enabled here (it
#   holds the box awake during runs, which is a scheduling decision); the command is printed.
#   The shipped script is verified in place by `nudge.ps1 -Check`, which reports the host idle
#   counter either side of its tap (measured 2026-12-08: 4000 ms -> 47 ms).
# v1.21 (2026-12-02, the GPU clock lock gets a grant): `model bench` cannot lift the Modern
#   Standby clamp through `sudo nvidia-smi` — the binary is only on PATH via ~/.npm-global/bin,
#   which sudo strips, and sudoers grants nothing for it ("sudo: 'nvidia-smi': command not
#   found", measured 2026-12-02).  The one privileged operation is now bin/gpu-clock-lock.sh,
#   installed to /usr/local/sbin and granted by NAME in one validated drop-in; the helper itself
#   bounds its argument to the device's reported clock range.
# v1.20 (2026-11-22, the repo import shim is INSTALLED, not assumed): docs/inspection.md
#   states that `.venv/lib/python3.14/site-packages/ubuntu_console.pth` is what gives
#   `import tools` / `import kgraph` their resolution, and NOTHING WROTE IT — the file
#   existed only as a hand-made artefact on the boxes.  A fresh venv therefore had no
#   shim, and every spawned script failed exactly the way CI did on 2026-11-22
#   (`ModuleNotFoundError: No module named 'tools'`, four separate consumer suites).
#   install.sh now writes it for each `.venv/lib/python3*/site-packages`, with the same
#   four paths pytest.ini declares, and rewrites only when the content differs.
# v1.19 (2026-11-22, drop-ins are FILES, not links): OpenClaw's service installer
#   refuses to rewrite a service definition it finds behind a symlink, so
#   `openclaw gateway install --force` stopped dead on
#   openclaw-gateway.service.d/50-oom-score.conf (SERVICE_DEFINITION_UNKNOWN:
#   [symlink], measured on this box). A drop-in destination is now written as a REAL
#   FILE carrying the same content; `rm -f` runs first, because installing onto the
#   old link writes THROUGH it into this repo's source. Units are still linked.
# v1.18 (2026-11-05, arm the patch self-heal): linking a unit starts nothing, and the
#   patch self-heal was the one timer whose absence is SILENT.  The tick (v14) existed
#   and install.sh linked it, but nothing scheduled it — the crontab it was designed
#   around was absent on this box — so a companion update reverted the daemon guard and
#   it stayed reverted until a human ran the patcher by hand.  The installer now enables
#   and starts qwen-guard-selfheal.timer explicitly (only that timer; installing a unit
#   must not arm every timer on the box).
# v1.17 (2026-10-31, physical-path links): REPO is now resolved with `pwd -P` so every
#   link the installer writes points at the repo's PHYSICAL path, not at a convenience
#   symlink the user may later delete.  Measured before this: run through the
#   ~/ubuntu-console symlink, `pwd` (logical) made REPO=/home/wayne/ubuntu-console, and
#   45 links (4 hooks + 41 ~/.local/bin) were born pointing at that symlink path.
# v1.16 (2026-10-30, repo relocation): `systemctl --user enable` records an ABSOLUTE
#   path in *.wants/ when the unit file is itself a symlink into this repo, so moving the
#   repo left six lanes and eight timers ENABLED IN NAME ONLY - dangling links, units
#   systemd could no longer load, and an install that still reported success.  A dangling
#   enable link whose basename names a unit installed here is now repointed at the unit
#   NAME (systemd's own relative shape), so it also survives the NEXT move.
# v1.15 (2026-10-30): the ~/.bashrc loader is now a TRACKED TEMPLATE (dotfiles/bashrc)
#   rendered by this script instead of a heredoc inside it — so the installed loader has
#   its own history and diff rather than existing only as a fragment of a 700-line
#   installer. The rendered file names the profile path DIRECTLY, and the refresh rule
#   now rewrites a loader that reaches it through a SYMLINK as well as one that names a
#   dead path. Measured before this: the loader read /home/wayne/ubuntu-console/… (a
#   symlink), so removing that convenience link would have turned every new shell into
#   "[WARNING] Tactical Console Profile not found".
# v1.14 (2026-10-30): a symlink that points into this repo but belongs to ANOTHER
#   host profile is disabled (best effort, named) and removed.  Skipping it was not
#   enough on a box installed before this layer: measured 2026-10-30, the ASUS box
#   kept this repo's CPU lane as a live, enabled and failing unit.
# v1.13 (2026-10-29, host profiles): the installer resolves WHICH box it is on
#   (tools/host-profile.sh) before linking systemd units, and links only the units
#   marked `# install-profile: <id>` for that profile plus the unmarked shared set.
#   No profile is a hard refusal: linking every lane on an unknown machine is how a
#   CUDA lane naming this box's model file lands on a different box.  The id is
#   chosen by LLM_HOST_PROFILE or ~/.llm/host-profile, else detected from arch + card.
# v1.12 (2026-10-24, card SYSTEMD-DROPIN-INSTALL-001): a `systemd/*.conf` is a DROP-IN
#   source, not a unit. The user-unit loop skipped only directories, so every .conf was
#   linked into ~/.config/systemd/user/ as a non-unit stray that systemd ignored silently —
#   while the drop-in destination each file documents was never created, leaving a fresh box
#   with the strays and none of the settings. Each .conf now declares its own destinations on
#   `# install-dropin: <unit> <name>` lines (`system/<unit>` for the root-owned set); this
#   installer reads them, links the user ones into <unit>.d/, copies the root-owned ones under
#   the existing `sudo -n` gate, removes a stray an older install left behind, and WARNS on a
#   .conf that declares no destination rather than installing nothing.
# v1.11 (2026-10-08, card c0c6df3d): the VS Code Testing results-logger's two halves are
#   now delivered from this repo — tools/vscode-pytest-log/vscode-pytest-log-patch.py and
#   tools/vscode-pytest-log/vscode_pytest_log.py — so the patch bin/qwen-guard-selfheal.sh
#   re-applies every cron tick has a source anyone can read.  They are tracked under tools/,
#   not bin/, because the shell lint gate treats every bin/* file as a shell script; the two
#   links below deliver them to ~/.local/bin and ~/.local/lib/vscode-pytest-log/.
# v1.10 (2026-10-03, card 5c20ae57): the legacy unit ALIAS loop runs AFTER the
#   systemd/* linking loop (it ran before it, so on a FIRST install the target
#   units did not exist yet and every alias was skipped), and a skipped alias now
#   names its missing target on stderr instead of passing silently.
VERSION="1.35"
# The pre-commit RUNNER, not a hook: .pre-commit-config.yaml pins the hook repos (ruff
# v0.15.20, pre-commit-hooks v5.0.0) and this pins the binary that executes them.
# precommit_install below puts it in the repo venv; the version matters because a
# runner update can change hook dispatch, so it is a deliberate change, like ruff.
PRE_COMMIT_VERSION="4.7.0"
set -euo pipefail

# --version (diagnostic; also keeps VERSION referenced, so no SC2034 suppression).
if [[ "${1:-}" == "--version" || "${1:-}" == "-V" ]]
then
    echo "install.sh $VERSION"
    exit 0
fi

# --print-sudo: emit ONLY the privileged steps a passwordless-sudo-less install would
# otherwise print as paste-hostile prose.  Kept beside --version so the contract is
# visible in one place: this installer never runs sudo interactively, it records.
if [[ "${1:-}" == "--print-sudo" ]]
then
    PRINT_SUDO=1
fi

REPO="$(cd "$(dirname "$0")" && pwd -P)"
PROFILE_PATH="$REPO/tactical-console.bashrc"
# The ~/.bashrc loader is a TRACKED template (dotfiles/bashrc), rendered here with
# this clone's profile path. It used to be a heredoc in this script; v1.15 moved
# it into the repo so the installed loader has its own history and diff.
BASH_RC_TEMPLATE="$REPO/dotfiles/bashrc"

# warn — Report a problem on stderr.  This is the ONLY place in this script that
# writes to stderr (inspection §10.7): every message below is routed through it,
# so the redirect exists once rather than at each call site.  Each argument
# prints on its own line.
warn() {
    printf '%s\n' "$@" >&2
}

# Accumulators for sudo_step; declared here so print_sudo_script can read them.
_sudo_steps=()
_sudo_labels=()

# sudo_step — Record one privileged command this install could NOT apply.
#
# WHY THIS EXISTS: these lines used to be printed as `run: sudo install ...` prose
# on stderr.  Prose in a terminal is a paste hazard — a user selecting the warning
# and pasting it gets `1.: command not found`, `+:`/`four:` "command not found",
# and a LIVE `sudo` that consumes a password before failing on a literal `...`.
# Every command is therefore recorded here and emitted as its own script by
# `--print-sudo`, so applying them is copy-paste-free:
#   ./install.sh --print-sudo | sudo bash
# $1 is a human label ("system units"); the rest are commands, unprefixed.
sudo_step() {
    local label="$1"
    shift
    _sudo_labels+=("$label")
    local joined=""
    local c
    for c in "$@"
    do
        # Commands are emitted VERBATIM: they are already fully formed with absolute
        # paths, and %q output cannot be pasted back as a command (it escapes the
        # spaces as `install\ -m\ ...`). Paths here are repo-absolute and contain no
        # spaces, so verbatim is both safe and runnable.
        joined+="$c"$'\n'
    done
    _sudo_steps+=("$joined")
}

# print_sudo_script — Emit the accumulated privileged steps as a runnable script.
print_sudo_script() {
    local i
    printf '#!/usr/bin/env bash\n'
    printf '# Generated by %s --print-sudo — review before running.\n' "${0##*/}"
    printf 'set -euo pipefail\n\n'
    if (( ${#_sudo_steps[@]} == 0 ))
    then
        printf 'echo "Nothing to do: this install needed no privileged steps."\n'
        return 0
    fi
    for i in "${!_sudo_steps[@]}"
    do
        printf '# ── %s\n' "${_sudo_labels[$i]}"
        printf '%s\n' "${_sudo_steps[$i]}"
    done
}

# ── Host profile (WHICH box this is) ─────────────────────────────────────────
# This repo serves more than one machine, and a machine-specific lane unit must
# never be linked onto the wrong one: a CUDA lane pointing at this box's model
# file would start on another box and fail, or, worse, serve the wrong card's
# model.  Every `systemd/*` unit that is not shared carries
# `# install-profile: <id>`; this installer links the shared ones plus the ones
# marked for the resolved profile and skips the rest BY NAME.
#
# No profile here is a REFUSAL, not a default: an install is the moment the box's
# identity must be settled, and linking every unit on an unknown machine is
# exactly the defect this block prevents.  The override (LLM_HOST_PROFILE, or an id
# on a line in ~/.llm/host-profile) is stated in the message.
# shellcheck source=/dev/null
source "$REPO/tools/host-profile.sh"
if ! HOST_PROFILE="$(tac_host_profile_selected)"
then
    warn "ERROR: cannot determine this host's profile — refusing to install lane units." \
         "       Profiles: $(tac_host_profile_ids | tr '\n' ' ')" \
         "       Fix: record this box's id on a line in ~/.llm/host-profile" \
         "            (or export LLM_HOST_PROFILE=<id>), then re-run ./install.sh"
    exit 2   # 2 = usage: this machine has no resolvable host profile
fi
echo "  host profile: $HOST_PROFILE"

# Append the tactical-console loader block to a target shell rc file.
append_loader_block() {
    cat <<LOADER
# Tactical Console loader
# Appended to a ~/.bashrc that already existed, so the rest of that file stays.
# The path is written LITERALLY and directly — see dotfiles/bashrc for why this
# loader must never reach the profile through a symlink (v1.15).
if [[ -f "$PROFILE_PATH" ]]
then
    source "$PROFILE_PATH"
else
    echo "[WARNING] Tactical Console Profile not found at $PROFILE_PATH"
fi

# end of file
LOADER
}

# Create or update a symlink from source to destination safely.
link() {
    local src="$REPO/$1" dest="$2"
    if [[ "${PRINT_SUDO:-0}" == "1" ]]; then echo "  $dest -> $src"; return 0; fi
    mkdir -p "$(dirname "$dest")"
    ln -sf "$src" "$dest"
    echo "  $dest -> $src"
}

# dropin — install a drop-in destination as a REAL FILE, never a symlink.
#
# OpenClaw's service installer refuses to rewrite a service definition it finds
# behind a link: `openclaw gateway install --force` stopped on
# openclaw-gateway.service.d/50-oom-score.conf with SERVICE_DEFINITION_UNKNOWN:
# [symlink] and would not replace the link or its target (measured 2026-11-22).
# A drop-in is small, static configuration, so the deployment writes the file.
#
# rm -f FIRST, every time the destination may be a link: `install`/`cp` onto a
# symlink writes THROUGH it, which here would edit this repo's own source instead
# of replacing the box copy.
dropin() {
    local src="$REPO/$1" dest="$2"
    if [[ "${PRINT_SUDO:-0}" == "1" ]]; then echo "  $dest (copy of $src)"; return 0; fi
    mkdir -p "$(dirname "$dest")"
    if [[ ! -L "$dest" ]] && cmp -s "$src" "$dest"
    then
        echo "  $dest - already current (skipped)"
        return 0
    fi
    rm -f "$dest"
    install -m 0644 "$src" "$dest"
    echo "  $dest (copy of $src)"
}

# deps_install <repo> — the CI toolchain and the kgraph runtime deps, into the repo venv.
#
# WHY (measured 2026-12-11): `.venv` is uv-created and carries NO pip, so nothing installs
# dependencies locally.  ci.yml installs .github/ci-requirements.txt and
# scripts/pyproject.toml declares numpy/scipy for kgraph's PRIMARY centrality path — neither
# reached this box's venv, so every commit logged "Eigenvector centrality (numpy) failed
# (No module named 'numpy'); using per-component fallback" and the tool silently used its
# weaker path.  uv first (no pip here), pip as the fallback, the exact command printed when
# neither exists.  SILENT when numpy and scipy both import, so a re-install says nothing.
deps_install() {
    local repo="$1" uv_bin
    local py="$repo/.venv/bin/python3"
    local req="$repo/.github/ci-requirements.txt"
    if [[ ! -x "$py" ]]
    then
        echo "  no .venv/bin/python3 — dependencies are skipped (create the venv, then re-run)"
        return 0
    fi
    # uv writes `version_info = 3.14` (major.minor); the VS Code Python extension needs the
    # FULL version or it logs "Invalid version ... micro: -1" and refuses the environment,
    # which makes the whole suite look absent (measured 2026-12-12).  Idempotent and silent
    # when already correct.
    "$repo/tools/venv-version-info.sh" "$repo/.venv" >/dev/null 2>&1 \
        || echo "  WARNING: could not normalise .venv/pyvenv.cfg (VS Code may label it 3.x)"
    if "$py" -c 'import numpy, scipy' >/dev/null 2>&1
    then
        echo "  $py — kgraph runtime deps present (numpy, scipy; skipped)"
        return 0
    fi
    if uv_bin="$(command -v uv)"
    then
        if "$uv_bin" pip install --python "$py" -r "$req" &&
           "$uv_bin" pip install --python "$py" "numpy>=1.26" "scipy>=1.11"
        then
            echo "  $py (CI toolchain + kgraph runtime deps via uv)"
            return 0
        fi
        warn "  dependency install via uv FAILED — kgraph falls back to per-component centrality"
        warn "    $uv_bin pip install --python $py -r $req numpy scipy"
        return 0
    fi
    if [[ -x "$repo/.venv/bin/pip" ]]
    then
        if "$repo/.venv/bin/pip" install --quiet -r "$req" "numpy>=1.26" "scipy>=1.11"
        then
            echo "  $py (CI toolchain + kgraph runtime deps via pip)"
            return 0
        fi
    fi
    warn "  WARNING: no uv and no pip in .venv — dependencies were NOT installed"
    warn "           install uv, then: uv pip install --python $py -r $req numpy scipy"
}

# pythonpath_pth <repo> — write the repo's import shim into every venv it finds.
#
# `.venv/.../ubuntu_console.pth` is the mechanism docs/inspection.md names for
# `import tools` resolving outside pytest, and nothing in this repo created it: the
# file was hand-made per box, so a fresh venv had none and every SPAWNED python died
# with `ModuleNotFoundError: No module named 'tools'` (measured 2026-11-22 in CI, and
# the same shape would hit a new box).  The four paths are pytest.ini's `pythonpath`
# list, so the venv, pytest and the CI workflow env cannot drift apart.
#
# Rewritten only when the content differs, so a re-install is silent; a venv-less
# checkout gets one line saying so rather than a silent skip.
pythonpath_pth() {
    local repo="$1" sp pth tmp found=0
    for sp in "$repo"/.venv/lib/python3*/site-packages
    do
        [[ -d "$sp" ]] || continue
        found=1
        pth="$sp/ubuntu_console.pth"
        tmp="$sp/.ubuntu_console.pth.tmp"
        printf '%s\n' "$repo" "$repo/scripts" "$repo/tools" "$repo/nas/butler/scripts" > "$tmp"
        if cmp -s "$tmp" "$pth"
        then
            rm -f "$tmp"
            echo "  $pth - already current (skipped)"
            continue
        fi
        mv -f "$tmp" "$pth"
        echo "  $pth (repo import shim)"
    done
    if [[ "$found" == "0" ]]
    then
        echo "  no .venv/lib/python3*/site-packages — the repo import shim is skipped"
    fi
    return 0
}

# precommit_install <repo> — install the pinned pre-commit RUNNER into the repo venv.
#
# tools/hooks/pre-commit runs `.venv/bin/pre-commit run` over the staged .py set.  Nothing
# installed the runner, so a fresh venv made the hook print "pre-commit not found — Python
# gates skipped" and report the commit green while only the shell gates had run (measured
# 2026-12-08 and 2026-12-09).  This venv is created by uv and carries NO pip, so uv is the
# first path; a pip-bearing venv is the fallback; with neither, the exact command is
# printed rather than the install being called complete.  Already-at-the-pin is silent, so
# a re-install does not churn the venv.
precommit_install() {
    local repo="$1" uv_bin have
    local pc="$repo/.venv/bin/pre-commit"
    if [[ ! -x "$repo/.venv/bin/python3" ]]
    then
        echo "  no .venv/bin/python3 — pre-commit is skipped (create the venv, then re-run)"
        return 0
    fi
    have=""
    if [[ -x "$pc" ]]
    then
        have="$("$pc" --version)" || have=""
    fi
    if [[ "$have" == "pre-commit $PRE_COMMIT_VERSION" ]]
    then
        echo "  $pc — already at pre-commit $PRE_COMMIT_VERSION (skipped)"
        return 0
    fi
    if uv_bin="$(command -v uv)"
    then
        if "$uv_bin" pip install --python "$repo/.venv/bin/python3" "pre-commit==$PRE_COMMIT_VERSION"
        then
            echo "  $pc (pre-commit $PRE_COMMIT_VERSION via uv)"
            return 0
        fi
        warn "  pre-commit install via uv FAILED — the commit hook will skip the Python gates"
        warn "    $uv_bin pip install --python $repo/.venv/bin/python3 pre-commit==$PRE_COMMIT_VERSION"
        return 0
    fi
    if [[ -x "$repo/.venv/bin/pip" ]]
    then
        if "$repo/.venv/bin/pip" install --quiet "pre-commit==$PRE_COMMIT_VERSION"
        then
            echo "  $pc (pre-commit $PRE_COMMIT_VERSION via pip)"
            return 0
        fi
        warn "  pre-commit install via pip FAILED — the commit hook will skip the Python gates"
        warn "    $repo/.venv/bin/pip install pre-commit==$PRE_COMMIT_VERSION"
        return 0
    fi
    warn "  no uv and no pip in the venv — the commit hook will skip the Python gates"
    warn "    uv pip install --python $repo/.venv/bin/python3 pre-commit==$PRE_COMMIT_VERSION"
    return 0
}

# Install a thin executable launcher wrapper in ~/.local/bin.
launcher() {
    local src="$REPO/$1" dest="$2"
    # Fail closed on a non-executable source.  The shim execs it, so a missing exec
    # bit produces "Permission denied" at RUN time — on a lane start, from systemd,
    # far from here.  git records the exec bit, so the fix is chmod +x + commit the
    # mode; catching it here is the difference between a loud install and a silent
    # breakage discovered by a lane that will not come up.
    if [[ ! -x "$src" ]]; then
        warn "  ERROR: $src is not executable — refusing to install a broken shim" \
             "         Fix: chmod +x $src  (and commit the mode change)"
        return 1
    fi
    if [[ "${PRINT_SUDO:-0}" != "1" ]]
    then
        mkdir -p "$(dirname "$dest")"
        printf '#!/usr/bin/env bash\nexec %q "$@"\n' "$src" > "$dest"
        chmod 755 "$dest"
    fi
    echo "  $dest -> launcher for $src"
}

echo "Installing Tactical Console from $REPO ..."
echo ""

# ── ~/.bashrc: render the tracked template ──────────────────────────────────
# write_thin_bashrc — render dotfiles/bashrc with THIS clone's profile path.
# The rendered file names an ABSOLUTE path directly; it never reaches the profile
# through a symlink such as ~/ubuntu-console, because removing that convenience
# link would turn every new shell into a "[WARNING] not found" (v1.15).
write_thin_bashrc() {
    local template="$BASH_RC_TEMPLATE"
    local target="$HOME/.bashrc"
    local staged
    if [[ ! -f "$template" ]]
    then
        warn "ERROR: missing $template — cannot render ~/.bashrc" \
             "       (the template is tracked: git -C \"$REPO\" checkout dotfiles/bashrc)"
        return 1
    fi
    staged=$(mktemp) || return 1
    if ! sed "s|@TACTICAL_PROFILE@|$PROFILE_PATH|g" "$template" > "$staged"
    then
        warn "ERROR: could not render $template into $target"
        rm -f "$staged"
        return 1
    fi
    if [[ "${PRINT_SUDO:-0}" == "1" ]]; then rm -f "$staged"; echo "  ~/.bashrc - would render from $template"; return 0; fi
    chmod 600 "$target" 2>/dev/null || true
    cat "$staged" > "$target"
    rm -f "$staged"
    chmod 444 "$target" 2>/dev/null || true
}

# Thin ~/.bashrc loader (rendered from the tracked template, never symlinked)
if [[ ! -f "$HOME/.bashrc" ]]
then
    if write_thin_bashrc
    then
        echo "  ~/.bashrc - created thin loader (rendered from dotfiles/bashrc)"
    else
        warn "  WARNING: ~/.bashrc was not created"
    fi
else
    # Which profile does ~/.bashrc already load, if any? Only a `source`/`.`
    # line counts (matching the bare filename would false-positive on prose).
    _loader_ref=$(grep -E '^[[:space:]]*(source|\.)[[:space:]]+' "$HOME/.bashrc" 2>/dev/null \
                  | grep -oE '[^"[:space:]]*tactical-console\.bashrc' | head -1 || true)
    _loader_needs_fix=0
    _loader_why=""
    if [[ -n "$_loader_ref" && "$_loader_ref" != "$PROFILE_PATH" && "$_loader_ref" != *'$'* ]]
    then
        if [[ ! -f "$_loader_ref" ]]
        then
            # A LITERAL path that no longer exists: the repo moved, so refresh the
            # line — otherwise every new shell warns "not found at <old path>" and a
            # re-run of this installer would keep skipping it.
            _loader_needs_fix=1
            _loader_why="stale"
        else
            # The path resolves TODAY, but through a symlink (~/ubuntu-console was
            # the common case). That is a warning waiting for the day the link is
            # removed: the loader must name the repo directly (v1.15).
            _loader_resolved=$(readlink -f "$_loader_ref" 2>/dev/null || true)
            if [[ -n "$_loader_resolved" && "$_loader_resolved" != "$_loader_ref" ]]
            then
                _loader_needs_fix=1
                _loader_why="symlinked"
            fi
        fi
    fi
    if [[ "$_loader_needs_fix" -eq 1 ]]
    then
        chmod 600 "$HOME/.bashrc" 2>/dev/null || true
        _tmp_bashrc=$(mktemp) || _tmp_bashrc=""
        if [[ -n "$_tmp_bashrc" ]]
        then
            while IFS= read -r _line || [[ -n "$_line" ]]
            do
                printf '%s\n' "${_line//"$_loader_ref"/$PROFILE_PATH}"
            done < "$HOME/.bashrc" > "$_tmp_bashrc"
            cat "$_tmp_bashrc" > "$HOME/.bashrc"
            rm -f "$_tmp_bashrc"
            if [[ "$_loader_why" == "symlinked" ]]
            then
                echo "  ~/.bashrc - loader path $PROFILE_PATH (was symlinked via $_loader_ref)"
            else
                echo "  ~/.bashrc - refreshed stale loader path"
            fi
        else
            warn "  WARNING: could not refresh the loader path in ~/.bashrc"
        fi
    elif [[ -n "$_loader_ref" ]]
    then
        echo "  ~/.bashrc - loader already present (skipped)"
    else
        # Temporarily unlock before appending (file may already be 444 from a prior install)
        chmod 600 "$HOME/.bashrc" 2>/dev/null || true
        {
            printf '\n'
            append_loader_block
        } >> "$HOME/.bashrc"
        echo "  ~/.bashrc - appended Tactical Console loader"
    fi
fi
# Lock ~/.bashrc read-only so no one accidentally adds config to it directly.
# The canonical profile lives in tactical-console.bashrc; ~/.bashrc is a thin
# loader only.  chmod 600 before any write, chmod 444 after.
chmod 444 "$HOME/.bashrc" 2>/dev/null \
    || warn "  WARNING: could not set ~/.bashrc read-only (continuing)"
echo "  ~/.bashrc - set read-only (mode 444)"

# Standalone scripts → ~/.local/bin/
# Scripts in this list are installed as a short `exec` SHIM at the stable path
# rather than a symlink into the repo: they are invoked by systemd units and by
# the watchdog, and a shim keeps the stable path real (no symlink to rely on)
# while the implementation stays repo-owned.
#
# llama-cuda-server / llama-xe-server / llama-cpu-server are the lane launchers:
# they decide, from the constants, which BUILD serves which card (and, for the CPU
# tier, that no card is involved at all), so that answer is a reviewed line in git
# instead of a repointable symlink.
for f in "$REPO"/bin/*
do
    [[ -f "$f" ]] || continue
    _bn="${f##*/}"
    case "$_bn" in
        llama-gpu-clear.sh|gpu-busy.sh|llama-cuda-server|llama-xe-server|llama-cpu-server)
            launcher "bin/$_bn" "$HOME/.local/bin/$_bn" ;;
        *)
            link "bin/$_bn" "$HOME/.local/bin/$_bn" ;;
    esac
done

# The VS Code Testing results-logger's TWO halves are tracked under tools/vscode-pytest-log/
# rather than bin/, because tools/lint.sh runs `bash -n` and shellcheck over every bin/*
# file — a Python file there fails both (measured: "syntax error near unexpected token `('",
# rc 2).  Each is delivered to the path its own consumer expects: the patcher onto
# ~/.local/bin, where bin/qwen-guard-selfheal.sh probes it by absolute path, and the recorder
# into ~/.local/lib/vscode-pytest-log, where the patched extension wrapper imports it from.
#
# Both are tracked so the patch the self-heal cron re-applies every tick has a source anyone
# can read, instead of existing only in ~/.local (card VSCODE-PYTEST-LOG-UNVERSIONED-001,
# c0c6df3d).
link "tools/vscode-pytest-log/vscode-pytest-log-patch.py" "$HOME/.local/bin/vscode-pytest-log-patch.py"
link "tools/vscode-pytest-log/vscode_pytest_log.py" "$HOME/.local/lib/vscode-pytest-log/vscode_pytest_log.py"

# The VS Code BATS test-runner's spawn-timeout patcher (2026-11-04) — the same
# FOREIGN-bundle class as its sibling above, and the same delivery: onto ~/.local/bin,
# where bin/qwen-guard-selfheal.sh probes it by absolute path.  A repaired FILE is not a
# running patch: the extension host evaluates the bundle once at activation, so the
# operator reloads the window after an --apply, which the tool now says itself.
link "tools/vscode-bats-timeout/vscode-bats-timeout-patch.py" "$HOME/.local/bin/vscode-bats-timeout-patch.py"

# Historical launcher names, forwarding to the canonical card launchers.  The
# investigator's pipeline/gpu/_llama_procs.py knows these names, so they must keep
# resolving; new work uses llama-cuda-server / llama-xe-server.
#
# rm -f FIRST, every time: these paths are currently symlinks, and a redirect into
# a symlink writes THROUGH it — overwriting the build binary it points at.  That
# is not hypothetical: it is the same shape as the cp-through-symlink that ate
# bin/llama-gpu-clear.sh earlier the same day.
for _alias in cuda-llama-server:cuda xe-llama-server:xe xe-llama-embed:xe
do
    _name="${_alias%%:*}"; _card="${_alias##*:}"
    if [[ -x "$HOME/.local/bin/llama-${_card}-server" ]]; then
        rm -f "$HOME/.local/bin/$_name"
        {
            printf '#!/usr/bin/env bash\n'
            printf '# Historical name — forwards to llama-%s-server (see docs/llm.md).\n' "$_card"
            printf 'exec %q "$@"\n' "$HOME/.local/bin/llama-${_card}-server"
        } > "$HOME/.local/bin/$_name"
        chmod 755 "$HOME/.local/bin/$_name"
        echo "  ~/.local/bin/$_name -> llama-${_card}-server"
    else
        warn "  WARNING: llama-${_card}-server not installed — skipped $_name"
    fi
done

# Retired launchers (2026-09-15, Wayne): llama-server-cuda pointed at
# build-cuda133, a third CUDA name on a build that serves nothing (documented
# rollback-only instead); llama-cli used the unrecorded ~/.local/opt build; and
# cuda-llama-phi4 served the retired Phi-4-mini lane, so it has no caller.  None
# is a lane, and each invited "which build is this?".  A symlink is removed
# outright; a generated one-line shim is removed only when its shebang proves it
# is ours, so a real binary that happened to take the name is left alone.
for _retired in llama-server-cuda llama-cli cuda-llama-phi4
do
    if [[ -L "$HOME/.local/bin/$_retired" ]]; then
        rm -f "$HOME/.local/bin/$_retired"
        echo "  removed retired launcher $_retired"
    elif [[ -f "$HOME/.local/bin/$_retired" ]] \
         && [[ "$(head -1 "$HOME/.local/bin/$_retired" 2>/dev/null)" == '#!/usr/bin/env bash' ]]; then
        rm -f "$HOME/.local/bin/$_retired"
        echo "  removed retired launcher shim $_retired"
    fi
done

# Additional utility scripts that are expected to be directly executable.
# tools/import-windows-env.sh is listed here, not under bin/, because
# scripts/load-vault-env.sh execs it by absolute path to refresh the Windows env
# bridge.  Nothing installed it, so the probe there never matched and
# TAC_VAULT_REFRESH_FROM_WINDOWS silently never refreshed anything (measured
# 2026-09-24).
for _rel in scripts/load-vault-env.sh scripts/oc-update-enhanced.sh \
            tools/import-windows-env.sh
do
    [[ -f "$REPO/$_rel" ]] || continue
    link "$_rel" "$HOME/.local/bin/${_rel##*/}"
done

# `oc health` PREFERS a richer checker when it finds one at
# $HOME/.openclaw/workspace/scripts/oc-health-check.py, and returns before its own
# rows when it does (scripts/09e-oc-health.sh).  Nothing placed the checker there,
# so that branch was dead code on every box while the file was maintained in this
# repo (measured 2026-09-24).  Symlink it into the path the probe reads.
if [[ -f "$REPO/scripts/oc-health-check.py" ]]
then
    link "scripts/oc-health-check.py" "$HOME/.openclaw/workspace/scripts/oc-health-check.py"
fi

# 14-wsl-extras.sh sources load-vault-env.sh from the vault directory, so place
# it there too — otherwise `TAC_LOAD_VAULT=1` silently loads nothing after a
# fresh install.
if [[ -f "$REPO/scripts/load-vault-env.sh" ]]
then
    mkdir -p "$HOME/.openclaw/credentials/vault"
    link "scripts/load-vault-env.sh" "$HOME/.openclaw/credentials/vault/load-vault-env.sh"
fi

# Systemd units
# `systemd/*` is the USER unit set (symlinked into ~/.config/systemd/user/).
# The subdirectory `systemd/system` is a separate, root-owned set and is skipped
# here by the -f test below — do not turn that test into a glob that recurses.
# A `*.conf` is NOT a unit: it is a drop-in, and it names its own destinations on
# `# install-dropin:` lines, which the block after this loop installs. Linking one
# here put a stray in the unit dir that systemd ignored silently (card
# SYSTEMD-DROPIN-INSTALL-001), so .conf files are skipped rather than linked.
#
# A unit marked `# install-profile: <id>` belongs to ONE box's lane set and is
# linked only where that id matches; an unmarked unit is shared infrastructure
# (watchdogs, timers, samplers) and is linked everywhere.  The marker is read from
# the file, beside the ExecStart it applies to, so a new lane cannot be added
# with its ownership declared in some other file.
for f in "$REPO"/systemd/*
do
    [[ -f "$f" ]] || continue
    _bn="${f##*/}"
    if [[ "$_bn" == *.conf ]]
    then
        continue
    fi
    _unit_profile="$(tac_host_unit_profile "$f")"
    if [[ "$_unit_profile" != "any" && "$_unit_profile" != "$HOST_PROFILE" ]]
    then
        echo "  skipped systemd/$_bn (belongs to profile: $_unit_profile)"
        continue
    fi
    link "systemd/$_bn" "$HOME/.config/systemd/user/$_bn"
done
unset _unit_profile

# The autotune keeper units, explicitly and by name (v1.34): the loop
# above links every shared unit, but checked on the ASUS 2026-12-26
# the keeper .service was linked and its .timer was not, so
# `systemctl --user is-enabled autotune-resume-keeper.timer` answered
# not-found and the keeper could not be armed even deliberately.
# Both units are installed here; the timer is deliberately NOT
# enabled — Wayne's decision, arming the keeper is his call, not an
# install side effect.  An enable the operator already set is left
# exactly as found.
for _keeper_unit in autotune-resume-keeper.service autotune-resume-keeper.timer
do
    link "systemd/$_keeper_unit" "$HOME/.config/systemd/user/$_keeper_unit"
done
unset _keeper_unit
echo "  autotune-resume-keeper.timer - installed, deliberately NOT enabled by the installer"
echo "    (Wayne's decision; arm it with: systemctl --user enable --now autotune-resume-keeper.timer)"

# ── Restart-resume panel reveal (tools/vscode-extensions/qwen-autofocus) ────
# The reveal has to run INSIDE VS Code's extension host: a background process cannot drive the command
# palette (measured 2026-12-11, two palette commands "sent" to a live window handle and neither reached
# the editor). This copies the repo's own source into the remote extension directory and says so — it
# never edits an extension this repo did not put there.
_resume_ext_src="$REPO/tools/vscode-extensions/qwen-autofocus"
_resume_ext_dir="$HOME/.vscode-server/extensions/local.qwen-autofocus-0.0.1"
if [[ -f "$_resume_ext_src/package.json" && -d "$HOME/.vscode-server/extensions" ]]; then
    mkdir -p "$_resume_ext_dir"
    cp "$_resume_ext_src/package.json" "$_resume_ext_src/extension.js" "$_resume_ext_dir/"
    echo "  local.qwen-autofocus - installed into $_resume_ext_dir (reveals the chat after a restart)"
else
    echo "  local.qwen-autofocus - skipped (no remote VS Code extension directory on this box)"
fi

# ── Stale links for a DIFFERENT profile ─────────────────────────────────────
# Skipping a unit is not enough on a box that was installed before this layer, or
# under a different profile: the old symlink stays in the unit dir and systemd keeps
# starting a lane that names another machine's model file. Measured 2026-10-30 — the
# ASUS box carried this repo's CPU lane as a live, ENABLED and failing unit exactly
# that way. So a symlink that points INTO this repo but is owned by another profile
# is disabled (best effort, its name reported) and removed. Only links into
# $REPO/systemd/ are touched; anything the operator owns is left alone.
#
# ...and the comparison is made on PHYSICAL paths.  Measured 2026-10-30 on the ASUS
# box: `~/ubuntu-console` is a symlink to this clone, so $REPO is
# the logical path while `readlink -f` returns the physical one.  (Measured when the
# clone root was still `~/github-wsl`; the root has since been renamed to `~/github`,
# and the fix is indifferent to which of the two you reach it through — that is the point.)  The sweep matched
# nothing and removed nothing — the v1.14 fix above, shipped, did not fire on the very
# box it was written for, while every test passed because a test fixture's repo root
# is not a symlink.  Same shape as "green because out of scope": the check was honest
# and its scope was the test's layout, not the box's.
_repo_phys="$(cd "$REPO" && pwd -P)"
for _stale in "$HOME"/.config/systemd/user/*
do
    [[ -L "$_stale" ]] || continue
    _stale_tgt="$(readlink -f "$_stale")" || continue
    [[ "$_stale_tgt" == "$_repo_phys"/systemd/* ]] || continue
    _stale_owner="$(tac_host_unit_profile "$_stale_tgt")"
    [[ "$_stale_owner" == "any" || "$_stale_owner" == "$HOST_PROFILE" ]] && continue
    if systemctl --user is-enabled --quiet "${_stale##*/}" 2>/dev/null
    then
        if ! systemctl --user disable "${_stale##*/}" >/dev/null 2>&1
        then
            warn "  WARNING: could not disable ${_stale##*/} before removing its link" \
                 "           it belongs to profile '$_stale_owner', not '$HOST_PROFILE'"
        fi
    fi
    rm -f "$_stale"
    echo "  removed ${_stale##*/} (belongs to profile: $_stale_owner)"
done
unset _stale _stale_tgt _stale_owner _repo_phys

# -- Enable-time links that name an ABSOLUTE path ----------------------------
# `systemctl --user enable` records WHERE the unit file is, and these units are
# themselves symlinks into this repo, so the enable link is a *.wants/*.requires
# entry naming an absolute path (`.../ubuntu-console/systemd/x.service`).  Nothing
# in this installer creates that path, so when the repo MOVES every enabled lane
# stays enabled in name only: the link dangles, systemd cannot load the unit, and
# the install still reports success -- measured 2026-10-30, a relocation left six
# lanes and eight timers dangling exactly that way.  Repairing a dangling link as a
# RELATIVE link to the unit NAME (systemd's own shape for a unit in this directory)
# also survives the next move.  Only a dangling link whose basename names a unit
# installed here is touched; anything else in those directories is the operator's.
for _want in "$HOME"/.config/systemd/user/*.wants/* "$HOME"/.config/systemd/user/*.requires/*
do
    [[ -L "$_want" ]] || continue
    [[ -e "$_want" ]] && continue
    _want_name="${_want##*/}"
    [[ -e "$HOME/.config/systemd/user/$_want_name" ]] || continue
    ln -sfn "../$_want_name" "$_want"
    echo "  repaired stale enable link ${_want#"$HOME"/} -> ../$_want_name"
done
unset _want _want_name

# ── Lane autostart follows the PROFILE, not hand state ──────────────────────
# The profile names the lanes this box serves.  Linking a unit is not a start
# decision, and nothing used to reconcile the ENABLED set with the table — so a
# lane armed on a previous profile, or by hand, kept autostarting beside the new
# primary.  Measured 2026-12-11 on asus-n1n-rtx-spark: llama-cuda-qwen3coder-30b-
# chat was still enabled and took the card at login (01:08:38 GMT) beside Qwen4,
# while the host conf has said since 2026-12-09 that Coder is absent from
# LLAMA_LANE_SPECS and "start it by hand only after stopping Qwen4".  The bench
# then had to stop it mid-run, printing "resident on the card but not in this
# box's lane table".
#
# THE RULE: the primary lane is enabled (llama-lane-retry.timer's premise); a
# table lane (LLAMA_LANE_SPECS / LLAMA_LANE_KEEP_UNITS) keeps its own boot state
# (the measure lane is started on demand); any OTHER profile-owned lane unit that
# is enabled is DISABLED by name — it is startable by hand, never at boot.
_repo_phys="$(cd "$REPO" && pwd -P)"
if tac_host_profile_apply >/dev/null 2>&1
then
    _spec_lanes=" "
    while IFS='|' read -r _sl _sp
    do
        [[ -n "$_sl" ]] && _spec_lanes+="$_sl "
    done <<< "${LLAMA_LANE_SPECS:-}"
    _keep_lanes=" ${LLAMA_LANE_KEEP_UNITS:-} "
    _primary="${TAC_HOST_PRIMARY_LANE:-}"
    for _u in "$HOME"/.config/systemd/user/llama-*.service
    do
        [[ -L "$_u" ]] || continue
        _bn="${_u##*/}"
        _tgt="$(readlink -f "$_u")"
        # Only this repo's symlinks, owned by THIS profile, and only lane units: a
        # watchdog or timer is shared infrastructure and is not judged here.
        [[ "$_tgt" == "$_repo_phys"/systemd/* ]] || continue
        [[ "$(tac_host_unit_profile "$_tgt")" == "$HOST_PROFILE" ]] || continue
        [[ "$_bn" =~ ^llama-(cuda|cpu|xe)- ]] || continue
        if [[ -n "$_primary" && "$_bn" == "$_primary" ]]
        then
            if ! systemctl --user is-enabled --quiet "$_bn" 2>/dev/null
            then
                systemctl --user enable "$_bn" >/dev/null 2>&1 \
                    || warn "  WARNING: could not enable $_bn (this box's primary lane)"
            fi
        elif [[ "$_spec_lanes" == *" $_bn "* || "$_keep_lanes" == *" $_bn "* ]]
        then
            continue   # a table lane: its boot state is the operator's / the tool's
        elif systemctl --user is-enabled --quiet "$_bn" 2>/dev/null
        then
            if systemctl --user disable "$_bn" >/dev/null 2>&1
            then
                # `disable` REMOVES a unit file that is itself a symlink (systemd reads
                # it as an alias), and these unit files are links into this repo — put
                # the alias back, or "start it by hand" would find no unit at all.
                ln -sfn "$_tgt" "$_u"
                systemctl --user daemon-reload >/dev/null 2>&1
                echo "  $_bn - disabled (not in this box's lane table; start it by hand)"
            else
                warn "  WARNING: could not disable $_bn - it would autostart beside ${_primary:-the lane}"
            fi
        fi
    done
    unset _u _bn _tgt _spec_lanes _keep_lanes _primary _sl _sp
else
    warn "  WARNING: host profile did not apply - lane autostart left as found"
fi
unset _repo_phys

# _unit_installed <unit> — is that system unit file present where systemd would load it?
# A drop-in is read only by a unit that exists, so a declared destination whose unit is
# absent on this box is a file for nobody. The search path is systemd's own; TAC_UNIT_DIRS
# overrides it so a case can answer without reading the machine it happens to run on.
_unit_installed() {
    local _dir
    local -a _dirs=(/etc/systemd/system /run/systemd/system /usr/local/lib/systemd/system
                    /usr/lib/systemd/system /lib/systemd/system)
    [[ -n "${TAC_UNIT_DIRS:-}" ]] && read -ra _dirs <<< "$TAC_UNIT_DIRS"
    for _dir in "${_dirs[@]}"
    do
        [[ -e "$_dir/$1" ]] && return 0
    done
    return 1
}

# ── Drop-in sources (systemd/*.conf) ─────────────────────────────────────────
# A .conf here is a drop-in for one or more units, and it declares every destination
# itself on `# install-dropin: <unit> <name>` lines (`system/<unit> <name>` for the
# root-owned set). Reading the mapping FROM THE FILE keeps it beside the setting it
# applies: a map inside this installer drifts the moment a .conf is added and the map
# is not, which is the defect this block closes (card SYSTEMD-DROPIN-INSTALL-001).
_dropin_user=()
_dropin_sys=()
for f in "$REPO"/systemd/*.conf
do
    [[ -f "$f" ]] || continue
    _src="${f##*/}"
    # A drop-in may belong to ONE box (v1.35): `# install-profile: <id>` beside
    # its destinations, read by the same helper units use.  Unmarked is `any`.
    _dropin_profile="$(tac_host_unit_profile "$f")"
    if [[ "$_dropin_profile" != "any" && "$_dropin_profile" != "$HOST_PROFILE" ]]
    then
        echo "  skipped systemd/$_src (belongs to profile: $_dropin_profile)"
        continue
    fi
    _declared=0
    while read -r _target _name _extra
    do
        _declared=1
        if [[ -z "$_target" || -z "$_name" || -n "$_extra" ]]
        then
            # Named rather than skipped: the destination a malformed line meant to give
            # would otherwise be installed nowhere.
            warn "  WARNING: systemd/$_src has a malformed '# install-dropin:' line — skipped"
            continue
        fi
        if [[ "$_target" == system/* ]]
        then
            _unit_declared="${_target#system/}"
            # A CI runner registration lives on ONE box — the X64 runners are SYSTEM units
            # on the Dell, and this aarch64 box's ARM64 runner is a USER unit — so a runner
            # drop-in is installed only where its unit is. Everything else declared here is
            # created by its own script, which may run after this installer; skipping those
            # would be a guess.
            if [[ "$_unit_declared" == actions.runner.* ]] \
                && ! _unit_installed "$_unit_declared"
            then
                echo "  $_unit_declared - unit not on this box (drop-in $_name skipped)"
                continue
            fi
            _dropin_sys+=("${_target#system/}|$_name|$_src")
        else
            # The USER-scope half of the same rule: this box's runner units are
            # `github-actions-runner*.service`, so install their drop-ins only where the
            # unit exists.  A non-runner user destination (openclaw-node, autotune-resume,
            # …) is created by its own script after this installer and is still written.
            if [[ "$_target" == github-actions-runner*.service ]] \
                && [[ ! -e "$HOME/.config/systemd/user/$_target" ]]
            then
                echo "  $_target - user unit not on this box (drop-in $_name skipped)"
                continue
            fi
            _dropin_user+=("$_target|$_name|$_src")
        fi
    done < <(sed -n 's/^# install-dropin:[[:space:]]*//p' "$f")
    if (( _declared == 0 ))
    then
        # Not silence: a .conf with no declaration would otherwise be installed
        # nowhere, and the setting it carries would simply be absent from the machine.
        warn "  WARNING: systemd/$_src declares no '# install-dropin:' line — NOT installed" \
             "           add one per destination: # install-dropin: <unit> <name>"
    fi
done

# An older install linked every systemd/* file here, so a .conf could be sitting in the
# unit dir as a non-unit symlink that systemd ignores without a word. Remove only the
# symlinks that point into this repo's systemd/ — anything else here is the operator's.
for _stray in "$HOME"/.config/systemd/user/*.conf
do
    [[ -L "$_stray" ]] || continue
    _stray_tgt=$(readlink -f "$_stray") || continue
    if [[ "$_stray_tgt" == "$REPO"/systemd/* ]]
    then
        rm -f "$_stray"
        echo "  removed stray $_stray (a drop-in source, not a unit)"
    fi
done
unset _stray _stray_tgt

for _row in "${_dropin_user[@]}"
do
    IFS='|' read -r _unit _name _src <<< "$_row"
    dropin "systemd/$_src" "$HOME/.config/systemd/user/$_unit.d/$_name"
done
unset _row _unit _name _src _dropin_profile

# Legacy UNIT names, as RELATIVE alias symlinks — deliberately not systemd's
# [Install] Alias=.  Because the unit files are themselves symlinks into this repo,
# `systemctl enable` materialises its alias with an ABSOLUTE target, and systemd
# then loads that as a SEPARATE unit: two units for one service, with is-active
# lying about both.  The investigator found this on 2026-09-15, after it had already
# put a live CUDA lane down — their name-keyed check read the lane as inactive, and
# ours could have added a second server to the card.  A relative symlink to the unit
# NAME merges the two: one Id, one state, both names.
#
# ORDER (card 5c20ae57): this loop runs AFTER the unit-linking loop above.  It used
# to run BEFORE it, so on a FIRST install the target unit did not exist yet and the
# `-e` guard skipped EVERY alias (a re-run happened to work, which hid it).  The
# else-branch now NAMES any target that is still absent instead of skipping quietly.
#
# llama-server-phi4.service is absent by design: its unit (the retired Phi-4-mini
# decomposition lane) was removed on 2026-09-15, so there is nothing to alias.
for _pair in llama-server.service:llama-xe-minicpm5-1b-chat.service \
             llama-embed-server.service:llama-xe-embeddinggemma-embed.service \
             llama-server-nvidia.service:llama-cuda-llama32-3b-chat.service \
             llama-server-8081.service:llama-cuda-qwen35-4b-pipeline.service
do
    _old="${_pair%%:*}"; _new="${_pair##*:}"
    if [[ -e "$HOME/.config/systemd/user/$_new" ]]; then
        ln -sfn "$_new" "$HOME/.config/systemd/user/$_old"
        echo "  ~/.config/systemd/user/$_old -> $_new (relative alias)"
    elif [[ -L "$HOME/.config/systemd/user/$_old" ]] \
         && [[ "$(readlink "$HOME/.config/systemd/user/$_old")" == "$_new" ]]
    then
        # The alias exists but its target does not: the target was removed above as
        # another host profile's.  A dangling alias still makes
        # `systemctl --user list-unit-files` name something nothing resolves, so it
        # goes with its target.  Only an alias pointing at THIS pair's target goes.
        rm -f "$HOME/.config/systemd/user/$_old"
        echo "  removed alias $_old (target $_new is not installed on this box)"
    else
        warn "  WARNING: alias $_old skipped — target $_new is not installed"
    fi
done

# Retired UNIT names (2026-09-15): the Phi-4-mini decomposition lane was removed
# from the repo, so its installed unit link and its legacy alias both dangle.
# Remove them explicitly — the alias target is a BARE name, so a "prune links whose
# target left the repo" pass cannot see it, and `systemctl --user list-unit-files`
# would keep listing a name nothing resolves to.
# llama-xe-qwen25-3b-chat.service joins them as a RENAME, not a removal: it became
# llama-xe-llama32-3b-chat.service on 2026-10-26 (the old name still claimed the
# weights the 2026-10-02 bake-off replaced), and it is retired with no alias.
# llama-cuda-embeddinggemma-embed.service is the same shape: the arm64 box's
# embedding lane became llama-cuda-qwen3embedding-embed.service on 2026-11-05 when
# the model was swapped from EmbeddingGemma to Qwen3-Embedding.
for _stale in llama-cuda-phi4-mini-decompose.service llama-server-phi4.service \
              llama-xe-qwen25-3b-chat.service llama-cuda-embeddinggemma-embed.service
do
    if [[ -L "$HOME/.config/systemd/user/$_stale" ]]; then
        rm -f "$HOME/.config/systemd/user/$_stale"
        echo "  removed retired unit $_stale"
    fi
done

if command -v systemctl >/dev/null 2>&1
then
    # Reported, not swallowed: a failed reload leaves the freshly linked units
    # invisible to systemd, and the next `so` then fails with a confusing
    # "unit not found" rather than naming the cause.
    systemctl --user daemon-reload >/dev/null 2>&1 \
        || warn "  WARNING: systemctl --user daemon-reload failed — user units may not be active until reloaded"

    # ARM the patch self-heal (v1.18).  Linking a unit starts nothing, and this is the
    # one timer whose absence is SILENT: a companion update reverts the daemon, CLI and
    # extension patches, this tick repairs them, and nothing else notices.  The crontab
    # the tick was designed around was ABSENT on this box (measured 2026-11-05), so the
    # installer arms it explicitly.  ONLY this timer — installing a unit must not start
    # every timer on the box.
    if [[ -e "$HOME/.config/systemd/user/qwen-guard-selfheal.timer" ]]
    then
        if systemctl --user enable --now qwen-guard-selfheal.timer >/dev/null 2>&1
        then
            echo "  qwen-guard-selfheal.timer - enabled (twice-hourly patch self-heal)"
        else
            warn "  WARNING: could not enable qwen-guard-selfheal.timer" \
                 "           the patch self-heal will not run until it is armed"
        fi
    fi

    # ARM the fleet reconcile (v1.x).  Linking a unit starts nothing, and a lane that is only
    # `linked` is not started at boot either — measured 2026-12-10: three reboots in one day
    # came up with the fleet on the hosted sweep model and the served lane down, and each
    # recovery was a human typing the line `fleet-model.sh status` printed.  Enabling the
    # reconcile is what makes that state self-correcting at boot; it writes a model default
    # only when a switch is pending or the fleet is on the sweep model with no slot.
    if [[ -e "$HOME/.config/systemd/user/fleet-model-reconcile.service" ]]
    then
        if systemctl --user enable fleet-model-reconcile.service >/dev/null 2>&1
        then
            echo "  fleet-model-reconcile.service - enabled (boot-time fleet reconcile)"
        else
            warn "  WARNING: could not enable fleet-model-reconcile.service" \
                 "           a reboot will leave a lost switch for a human to clear"
        fi
    fi

    # ARM the lane retry (v1.27).  A start whose ExecCondition refuses is SKIPPED, and
    # systemd never retries a skipped start, so a boot that lost the card left this box's
    # primary lane down while the fleet default pointed at it.  The timer asks again every
    # 5 minutes, gated by the same arbiter and by the heavy-job check, and costs one
    # `systemctl is-active` per tick while the lane serves.
    if [[ -e "$HOME/.config/systemd/user/llama-lane-retry.timer" ]]
    then
        if systemctl --user enable --now llama-lane-retry.timer >/dev/null 2>&1
        then
            echo "  llama-lane-retry.timer - enabled (5-minute lane retry while it is down)"
        else
            warn "  WARNING: could not enable llama-lane-retry.timer" \
                 "           a boot that loses the card will leave the lane down"
        fi
    fi
fi

# ── System units (/etc/systemd/system) ───────────────────────────────────────
# The user units above run as wayne.  Some host facts need root: 127.0.0.2 on lo,
# which OpenClaw's node-to-node traffic needs, cannot be brought up by a user unit.
# Those units live in systemd/system/ and are COPIED (not symlinked) into
# /etc/systemd/system: a root-owned unit pointing into a user's home is a
# boot-time dependency on that home being mounted and readable.
#
# This is install.sh's only privileged step, so it is deliberately narrow:
#   * `sudo -n` only — it must never prompt, or an unattended install would hang;
#   * with no passwordless sudo (CI, a container) it SKIPS with the commands to
#     run by hand, so an unprivileged install still completes;
#   * it enables AND starts each unit, so re-running install.sh repairs a machine
#     whose 127.0.0.2 is missing without needing a reboot.
_sys_units=()
for f in "$REPO"/systemd/system/*
do
    [[ -f "$f" ]] || continue
    _sys_units+=("${f##*/}")
done

if (( ${#_sys_units[@]} == 0 ))
then
    # Not silence: this repo ships tac-loopback0.service, so an empty set means
    # a broken checkout, and silently installing no systemd units would be
    # indistinguishable from a machine that needs none.
    warn "  WARNING: systemd/system/ holds no unit files (expected tac-loopback0.service)"
elif sudo -n true 2>/dev/null
then
    _sys_changed=0
    for _bn in "${_sys_units[@]}"
    do
        if cmp -s "$REPO/systemd/system/$_bn" "/etc/systemd/system/$_bn" 2>/dev/null
        then
            echo "  /etc/systemd/system/$_bn - already current (skipped)"
        else
            sudo install -m 644 "$REPO/systemd/system/$_bn" "/etc/systemd/system/$_bn"
            echo "  /etc/systemd/system/$_bn - installed"
            _sys_changed=1
        fi
    done
    if (( _sys_changed ))
    then
        sudo systemctl daemon-reload
    fi
    for _bn in "${_sys_units[@]}"
    do
        sudo systemctl enable "$_bn" >/dev/null 2>&1 \
            || warn "  WARNING: could not enable $_bn"
        if ! systemctl is-active --quiet "$_bn"
        then
            sudo systemctl start "$_bn" \
                || warn "  WARNING: $_bn failed to start — see: systemctl status $_bn"
        fi
    done
    unset _sys_changed
else
    sudo_step "system units" \
        "install -m 644 $REPO/systemd/system/*.service /etc/systemd/system/" \
        "systemctl enable --now ${_sys_units[*]}"
    warn "  WARNING: passwordless sudo unavailable — system units NOT installed" \
         "           Recorded, not run. Apply with: ./install.sh --print-sudo | sudo bash"
fi
unset _sys_units

# ── GPU clock lock helper (the bench's one privileged operation) ─────────────
# `model bench` measures the Modern Standby clamp unless it can raise the SM clock lock, and
# `sudo nvidia-smi` cannot do that here: the binary is only on PATH through
# ~/.npm-global/bin (sudo strips it) and sudoers grants nothing for it (measured 2026-12-02).
# The operation is therefore isolated in bin/gpu-clock-lock.sh, which bounds its own argument to
# the device's reported range, and granted by NAME in one drop-in. No shell, no wildcard, no
# user-supplied command name reaches root.
_clock_src="$REPO/bin/gpu-clock-lock.sh"
_clock_dest="/usr/local/sbin/gpu-clock-lock.sh"
_clock_sudoers="/etc/sudoers.d/50-gpu-clock-lock"
if [[ ! -f "$_clock_src" ]]
then
    warn "  WARNING: bin/gpu-clock-lock.sh is missing — the bench cannot lift the clock clamp"
elif sudo -n true 2>/dev/null
then
    if cmp -s "$_clock_src" "$_clock_dest" 2>/dev/null
    then
        echo "  $_clock_dest - already current (skipped)"
    else
        sudo install -o root -g root -m 755 "$_clock_src" "$_clock_dest" \
            || warn "  WARNING: could not install $_clock_dest"
        echo "  $_clock_dest - installed"
    fi
    _want_rule="${USER:-wayne} ALL=(root) NOPASSWD: ${_clock_dest}"
    # A drop-in is validated BEFORE it is put in place: an unparseable sudoers file locks sudo
    # out of the machine, which is the one failure an installer must never risk.
    _tmp_rule=$(mktemp)
    printf '%s\n' "$_want_rule" > "$_tmp_rule"
    if visudo -cf "$_tmp_rule" >/dev/null 2>&1
    then
        if cmp -s "$_tmp_rule" "$_clock_sudoers" 2>/dev/null
        then
            echo "  $_clock_sudoers - already current (skipped)"
        else
            sudo install -o root -g root -m 440 "$_tmp_rule" "$_clock_sudoers" \
                || warn "  WARNING: could not write $_clock_sudoers"
            echo "  $_clock_sudoers - installed"
        fi
    else
        warn "  WARNING: generated sudoers rule failed validation — NOT installed:" \
             "           $_want_rule"
    fi
    rm -f "$_tmp_rule"
else
    sudo_step "GPU clock lock helper" \
        "install -m 755 $_clock_src $_clock_dest" \
        "sh -c 'printf %s\\n \"$USER ALL=(root) NOPASSWD: $_clock_dest\" > $_clock_sudoers'"
    warn "  WARNING: passwordless sudo unavailable — the GPU clock lock is NOT granted" \
         "           Recorded, not run. Apply with: ./install.sh --print-sudo | sudo bash"
fi
unset _clock_src _clock_dest _clock_sudoers _want_rule

# ── Standby nudge (the host half of bin/standby-keeper.sh) ───────────────────
# The keeper HOLDS ONE SYSTEM POWER REQUEST for its lifetime, and resolves that script as
# %LOCALAPPDATA%\qwen\hold-awake.ps1 (STANDBY_KEEPER_HOLD_PS overrides).  Its previous
# intervention was a synthetic F15 event (dotfiles/nudge.ps1, still installed below because an
# interactive check of the tap is still worth having): measured 2026-12-15 that tap does NOT
# arrive from the contexts the keeper runs in — an agent shell and `systemd-run --user --scope`
# both read RESULT=NOT DELIVERED because neither is on the Windows input desktop — while it
# reported `nudge rc=0` (it exited 0 without testing delivery, and PowerShell returns 0 even for
# a -File that does not exist).  The box entered Modern Standby and stayed there for a whole
# autotune row.  A power request needs no desktop; synthetic input does.
#
# Both scripts live in the repo (dotfiles/) and are placed into the user-profile folder (not a
# hand-made C:\models, which Wayne asked to be rid of on 2026-12-14), so the defender's
# dependencies are versioned and installed rather than remembered.
#
# The TIMER IS NOT ENABLED HERE.  standby-awake.timer keeps the box awake whenever a measurement
# holds the card, which is a scheduling decision rather than an install step; the command is
# printed instead.  `hold-awake.ps1 -Check` proves the host accepts the request (rc 0 held, rc 1
# refused) — that is the check the keeper runs before it holds anything.
_nudge_src="$REPO/dotfiles/nudge.ps1"
_hold_src="$REPO/dotfiles/hold-awake.ps1"
# %LOCALAPPDATA%\qwen — resolved THROUGH the host.  C:\models existed only to hold these files
# and was a hand-made root directory an installer should not own (Wayne, 2026-12-14: "I dont wish
# c:/models to exist").  Asking Windows for the folder keeps the Windows username and the drive
# letter out of this script, and both boxes answer the same shape.
_nudge_dir=""
if [[ -d /mnt/c ]]
then
    _nudge_ps="$(command -v powershell.exe 2>/dev/null \
        || echo /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe)"
    # swallow-ok: no PowerShell leaves the directory empty, and the branch below reports the skip
    _nudge_win=$("$_nudge_ps" -NoProfile -NonInteractive \
        -Command '[Environment]::GetFolderPath("LocalApplicationData")' 2>/dev/null | tr -d '\r\n')
    if [[ -n "$_nudge_win" ]]
    then
        # swallow-ok: wslpath absent leaves the Windows literal, and the mkdir below then fails loudly
        _nudge_dir="$(wslpath -u "$_nudge_win" 2>/dev/null)/qwen"
    fi
    unset _nudge_ps _nudge_win
fi
for _ps_src in "$_hold_src" "$_nudge_src"
do
    _ps_name="${_ps_src##*/}"
    if [[ ! -f "$_ps_src" ]]
    then
        warn "  WARNING: dotfiles/$_ps_name is missing — the standby keeper cannot hold the card"
    elif [[ ! -d /mnt/c ]]
    then
        echo "  $_ps_name - skipped (no /mnt/c: this is not a WSL install)"
    elif [[ -z "$_nudge_dir" ]]
    then
        warn "  WARNING: cannot resolve %LOCALAPPDATA% — the standby keeper cannot hold the card"
    else
        _ps_dest="$_nudge_dir/$_ps_name"
        if mkdir -p "$_nudge_dir" 2>/dev/null && cmp -s "$_ps_src" "$_ps_dest" 2>/dev/null
        then
            echo "  $_ps_dest - already current (skipped)"
        elif cp -f "$_ps_src" "$_ps_dest" 2>/dev/null
        then
            echo "  $_ps_dest - installed"
        else
            warn "  WARNING: could not write $_ps_dest — the standby keeper cannot hold the card"
        fi
    fi
done
if [[ -d /mnt/c ]]
then
    echo "  NOTE: standby-awake.timer is NOT enabled by this installer (it holds the box awake" \
         "during runs). Arm it with: systemctl --user enable --now standby-awake.timer"
fi
unset _nudge_src _nudge_dir _ps_src _ps_name _ps_dest

# ── System drop-ins (/etc/systemd/system/<unit>.service.d) ───────────────────
# The same declarations, at the root-owned destinations: `system/<unit> <name>`.
# `sudo -n` only, as above — an unattended install must never hang on a prompt, and
# with no passwordless sudo the commands are printed instead of silently skipped.
if (( ${#_dropin_sys[@]} ))
then
    if sudo -n true 2>/dev/null
    then
        _sysd_changed=0
        for _row in "${_dropin_sys[@]}"
        do
            IFS='|' read -r _unit _name _src <<< "$_row"
            # The declaration carries the FULL unit name (`….service`), and a drop-in
            # directory is `<unit>.d` — appending `.service.d` here produced
            # `….service.service.d`, which systemd would never read.
            _dest="/etc/systemd/system/$_unit.d/$_name"
            if cmp -s "$REPO/systemd/$_src" "$_dest" 2>/dev/null
            then
                echo "  $_dest - already current (skipped)"
            else
                sudo install -Dm644 "$REPO/systemd/$_src" "$_dest"
                echo "  $_dest - installed"
                _sysd_changed=1
            fi
        done
        if (( _sysd_changed ))
        then
            sudo systemctl daemon-reload
        fi
        unset _sysd_changed
    else
        _dropin_cmds=()
        for _row in "${_dropin_sys[@]}"
        do
            IFS='|' read -r _unit _name _src <<< "$_row"
            _dest="/etc/systemd/system/$_unit.d/$_name"
            _dropin_cmds+=("install -Dm644 $REPO/systemd/$_src $_dest")
        done
        sudo_step "system drop-ins" "${_dropin_cmds[@]}"
        warn "  WARNING: passwordless sudo unavailable — system drop-ins NOT installed" \
             "           Recorded, not run. Apply with: ./install.sh --print-sudo | sudo bash"
        unset _dropin_cmds
    fi
fi
unset _dropin_sys _dropin_user _row _unit _name _src _unit_declared

# Git hooks — tracked in tools/hooks/ and activated through core.hooksPath, so
# the hooks are version-controlled and reviewable.  They used to live untracked
# in .git/hooks/, where they could not be diffed, reviewed, or shared between
# clones; the pre-commit hook and tools/lint.sh then drifted apart — their
# flags for shellcheck lived in two places and only one was ever updated.
if [[ -d "$REPO/tools/hooks" ]]
then
    if [[ "$(git -C "$REPO" config --get core.hooksPath 2>/dev/null || true)" == "$REPO/tools/hooks" ]]
    then
        echo "  hooks - core.hooksPath already points at tools/hooks (skipped)"
    elif git -C "$REPO" config core.hooksPath "$REPO/tools/hooks"
    then
        chmod +x "$REPO"/tools/hooks/* 2>/dev/null || true
        echo "  hooks - core.hooksPath set to tools/hooks"
    else
        warn "  WARNING: could not set core.hooksPath — git hooks will not run"
    fi
fi

# Qwen CLI agent hooks — tracked in tools/qwen-hooks/ and linked to the ABSOLUTE
# paths the CLI already has registered in ~/.qwen/settings.json.  The CLI names a
# hook by absolute path, so that path must keep resolving or the hook is silently
# disabled; the four files used to sit as loose, unversioned copies in
# ~/.qwen/hooks/ (post-edit-check.sh is one Wayne relies on).  A symlink keeps
# every registered path valid while the implementation stays repo-owned and
# reviewable beside docs/qwen-shell-guard-audit.md.  Deliberately NOT under
# tools/hooks/: that directory is core.hooksPath, so only real Git hook names
# belong in it.
if [[ -d "$REPO/tools/qwen-hooks" ]]
then
    for _qh in "$REPO"/tools/qwen-hooks/*
    do
        [[ -f "$_qh" ]] || continue
        link "tools/qwen-hooks/${_qh##*/}" "$HOME/.qwen/hooks/${_qh##*/}"
    done
    unset _qh
else
    warn "  WARNING: $REPO/tools/qwen-hooks is missing — the Qwen CLI hooks will NOT be installed"
fi

# The repo import shim last: it is what makes every script's spawned python able to
# `import tools`, and it depends only on the venv existing.
echo ""
echo "Repo import resolution:"
pythonpath_pth "$REPO"

echo ""
echo "Commit-hook Python gates:"
precommit_install "$REPO"
deps_install "$REPO"

if [[ "${PRINT_SUDO:-0}" == "1" ]]
then
    print_sudo_script
    exit 0
fi

echo ""
echo "Done. Run 'exec bash' to reload the profile."
echo ""
echo "LLM backend prerequisite (CUDA):"
echo "  CMAKE_ARGS='-DGGML_CUDA=on' FORCE_CMAKE=1 pip install 'llama-cpp-python[server]==0.3.23'"

# The ONE place the privileged steps surface: a single copy-paste-free command.
if (( ${#_sudo_steps[@]} ))
then
    echo ""
    echo "${#_sudo_steps[@]} privileged step group(s) could not be applied without a password."
    echo "Apply them all at once:"
    echo "  $(printf %q "$REPO/install.sh") --print-sudo | sudo bash"
fi

# end of file

# end of file marker
