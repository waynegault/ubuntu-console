#!/usr/bin/env bats
# ==============================================================================
# Unit — bin/gh (GitHub CLI token shim)
# ==============================================================================
# The shim exists because a `gh` call whose environment carries no GH_TOKEN falls
# through to the system credential store, and that fall-through is what activates
# org.freedesktop.secrets — which, with no default keyring present, creates one
# behind a password prompt (measured 2026-09-23; the caller was the ChatGPT/Codex
# VS Code extension's GitHub-media path, which runs `gh auth token --hostname
# github.com` from an environment that has no token).
#
# These cases pin the shim's contract: an explicit token is NEVER overridden, the
# bridged token is injected only into an environment that has none, an unusable
# bridge cache is reported rather than silently ignored, and the shim refuses to
# exec itself.
#
# Hermetic: the "real gh" is a fixture that records the token it was handed, and
# TAC_CACHE_DIR points into the test sandbox — /dev/shm is never read, and the
# real gh is never executed.
# ==============================================================================

# The "refuses to exec itself" case declares its expected exit code with `run -127`
# (bats BW01: a bare 127 normally means the test's own command was not found).
# Flags on `run` need bats >= 1.5, so say so — this fails loudly on an older bats
# instead of silently ignoring the flag.
bats_require_minimum_version 1.5.0

setup() {
    # -P: readlink -f below returns a canonical target, and install.sh writes one
    # (its own REPO is `pwd -P`), so a symlinked root would never compare equal.
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd -P)"
    SHIM_DIR="$BATS_TEST_TMPDIR/shim"
    REAL_DIR="$BATS_TEST_TMPDIR/real"
    CACHE_DIR="$BATS_TEST_TMPDIR/cache"
    SEEN="$BATS_TEST_TMPDIR/seen_token"
    mkdir -p "$SHIM_DIR" "$REAL_DIR" "$CACHE_DIR"

    # The installed shape: install.sh links bin/gh into ~/.local/bin, so the shim
    # is reached through a symlink. Reproduce that rather than copying the file.
    ln -s "$REPO_ROOT/bin/gh" "$SHIM_DIR/gh"

    cat > "$REAL_DIR/gh" <<'FAKE_GH'
#!/usr/bin/env bash
printf '%s' "${GH_TOKEN:-<unset>}" > "$SEEN"
printf 'argv: %s\n' "$*"
FAKE_GH
    chmod +x "$REAL_DIR/gh"

    # A PATH with no real gh in it, so the fixture is the only candidate: the shim
    # resolves the real gh itself and a linuxbrew gh must not leak into a test.
    TEST_PATH="$SHIM_DIR:$REAL_DIR:/usr/bin:/bin"
}

# A bin directory holding every system utility EXCEPT gh.
#
# The "no other gh on PATH" case used to run with PATH="$SHIM_DIR:/usr/bin:/bin" and
# assume that contained no gh.  Measured 2026-10-30 on the arm64 box: gh IS a distro
# package there (/usr/bin/gh, /bin/gh), so the shim found the REAL gh, gh answered
# `auth token` with the live credential from ~/.config/gh/hosts.yml, and the case
# printed it into the test output — a live token in a log, on a test that exists to
# stop tokens leaking. It also failed on the status, which is the only reason anyone
# would notice.
#
# Built once, not per test: it is ~2k symlinks.
setup_file() {
    NOGH_DIR="$BATS_FILE_TMPDIR/nogh-bin"
    mkdir -p "$NOGH_DIR"
    for _d in /usr/bin /bin; do
        for _f in "$_d"/*; do
            _n="${_f##*/}"
            [[ "$_n" == gh ]] && continue
            [[ -e "$NOGH_DIR/$_n" ]] || ln -s "$_f" "$NOGH_DIR/$_n" 2>/dev/null || true
        done
    done
    export NOGH_DIR
}

# Invoke the shim with the caller's own GH_TOKEN/GITHUB_TOKEN removed, whatever
# the surrounding shell happens to carry.
run_shim() {
    run env -u GH_TOKEN -u GITHUB_TOKEN PATH="$TEST_PATH" TAC_CACHE_DIR="$CACHE_DIR" \
        SEEN="$SEEN" "$SHIM_DIR/gh" "$@"
}

@test "gh shim: injects the bridged token when the caller has none" {
    printf 'export GH_TOKEN=%s\n' "'bridged-token-abc'" > "$CACHE_DIR/tac_win_api_keys"
    chmod 600 "$CACHE_DIR/tac_win_api_keys"

    run_shim auth token --hostname github.com
    [ "$status" -eq 0 ]
    [ "$(cat "$SEEN")" = "bridged-token-abc" ]
    # Arguments reach the real gh untouched.
    [[ "$output" == *"argv: auth token --hostname github.com"* ]]
}

@test "gh shim: never overrides a token the caller already has" {
    printf 'export GH_TOKEN=%s\n' "'bridged-token-abc'" > "$CACHE_DIR/tac_win_api_keys"
    chmod 600 "$CACHE_DIR/tac_win_api_keys"

    run env -u GITHUB_TOKEN PATH="$TEST_PATH" TAC_CACHE_DIR="$CACHE_DIR" SEEN="$SEEN" \
        GH_TOKEN=caller-token "$SHIM_DIR/gh" auth token
    [ "$status" -eq 0 ]
    [ "$(cat "$SEEN")" = "caller-token" ]
}

@test "gh shim: GITHUB_TOKEN counts as the caller having a token" {
    printf 'export GH_TOKEN=%s\n' "'bridged-token-abc'" > "$CACHE_DIR/tac_win_api_keys"
    chmod 600 "$CACHE_DIR/tac_win_api_keys"

    run env -u GH_TOKEN PATH="$TEST_PATH" TAC_CACHE_DIR="$CACHE_DIR" SEEN="$SEEN" \
        GITHUB_TOKEN=caller-token "$SHIM_DIR/gh" auth token
    [ "$status" -eq 0 ]
    [ "$(cat "$SEEN")" = "<unset>" ]
}

@test "gh shim: with no bridge cache gh runs unchanged, and says nothing" {
    run_shim auth token
    [ "$status" -eq 0 ]
    [ "$(cat "$SEEN")" = "<unset>" ]
    # No cache is the un-bridged case (CI): no decision was taken, so no noise —
    # the real gh's own stdout is the entire output.
    [ "$output" = "argv: auth token" ]
}

@test "gh shim: refuses a bridge cache that is not mode 600, and says so" {
    printf 'export GH_TOKEN=%s\n' "'bridged-token-abc'" > "$CACHE_DIR/tac_win_api_keys"
    chmod 644 "$CACHE_DIR/tac_win_api_keys"

    run_shim auth token
    [ "$status" -eq 0 ]
    [ "$(cat "$SEEN")" = "<unset>" ]
    [[ "$output" == *"refusing bridge cache"* ]]
    [[ "$output" == *"mode 644"* ]]
}

@test "gh shim: reports a cache that carries no GitHub token" {
    printf 'export OTHER_API_KEY=%s\n' "'not-a-gh-token'" > "$CACHE_DIR/tac_win_api_keys"
    chmod 600 "$CACHE_DIR/tac_win_api_keys"

    run_shim auth token
    [ "$status" -eq 0 ]
    [ "$(cat "$SEEN")" = "<unset>" ]
    [[ "$output" == *"carries no GH_TOKEN/GITHUB_TOKEN"* ]]
}

@test "gh shim: refuses to exec itself when no other gh is on PATH" {
    # `run -127` declares the expectation: bats warns (BW01) that a bare 127
    # normally means the test's OWN command was not found, and here it is the
    # shim's answer — "there is no gh to run" — that is under test.
    # TAC_GH_FALLBACK_DIRS pinned empty: the shim otherwise checks the known
    # install locations (linuxbrew), which on this box hold the REAL gh --
    # the exact live-credential leak this case exists to prevent.
    run -127 env -u GH_TOKEN -u GITHUB_TOKEN PATH="$SHIM_DIR:$NOGH_DIR" SEEN="$SEEN" \
        TAC_GH_FALLBACK_DIRS= "$SHIM_DIR/gh" auth token
    [ "$status" -eq 127 ]
    [[ "$output" == *"refusing to exec itself"* ]]

    # Belt and braces, and the reason this assertion exists at all: this case once ran
    # the real gh and printed a live credential into the test output. A token pattern
    # in the output of a token test is a FAILURE, not a curiosity.
    [[ "$output" != *"gho_"* ]]
    [[ "$output" != *"ghp_"* ]]
    [[ "$output" != *"github_pat_"* ]]
}

@test "gh shim: finds the real gh in a known install location when PATH lacks it" {
    # Bare non-interactive SSH on the Dell: PATH carries ~/.local/bin (the
    # shim) but not /home/linuxbrew/.linuxbrew/bin (the real gh), measured
    # 2026-12-28 -- `gh --version` and the git credential helper exited 127.
    # The fixture stands in for linuxbrew via TAC_GH_FALLBACK_DIRS; it is
    # deliberately NOT on PATH.
    printf 'export GH_TOKEN=bridged-token-abc\n' > "$CACHE_DIR/tac_win_api_keys"
    chmod 600 "$CACHE_DIR/tac_win_api_keys"
    run env -u GH_TOKEN -u GITHUB_TOKEN PATH="$SHIM_DIR:$NOGH_DIR" \
        TAC_CACHE_DIR="$CACHE_DIR" TAC_GH_FALLBACK_DIRS="$REAL_DIR" \
        SEEN="$SEEN" "$SHIM_DIR/gh" auth token --hostname github.com
    [ "$status" -eq 0 ]
    [ "$(cat "$SEEN")" = "bridged-token-abc" ]
    [[ "$output" == *"argv: auth token --hostname github.com"* ]]
}

@test "gh shim: auth status with a token is limited to the active account" {
    # Plain `gh auth status` enumerates stored accounts through the Secret
    # Service; on the Dell that tries to unlock the locked Default keyring
    # and hangs with no prompter in bare SSH (measured 2026-12-28: 60 s
    # timeout plain, 0.6 s with --active).  The shim inserts --active and
    # names it on stderr; TAC_GH_AUTH_STATUS_ALL=1 restores the plain form.
    printf 'export GH_TOKEN=bridged-token-abc\n' > "$CACHE_DIR/tac_win_api_keys"
    chmod 600 "$CACHE_DIR/tac_win_api_keys"
    run_shim auth status --hostname github.com
    [ "$status" -eq 0 ]
    [[ "$output" == *"argv: auth status --active --hostname github.com"* ]]
    [[ "$output" == *"limited to the active account"* ]]
    run env -u GH_TOKEN -u GITHUB_TOKEN PATH="$TEST_PATH" TAC_CACHE_DIR="$CACHE_DIR" \
        TAC_GH_AUTH_STATUS_ALL=1 SEEN="$SEEN" "$SHIM_DIR/gh" auth status
    [ "$status" -eq 0 ]
    [[ "$output" == *"argv: auth status"* ]]
    [[ "$output" != *"--active"* ]]
}

@test "gh shim: auth status without any token is passed through unchanged" {
    run_shim auth status
    [ "$status" -eq 0 ]
    [[ "$output" == *"argv: auth status"* ]]
    [[ "$output" != *"--active"* ]]
}

@test "gh shim: install.sh links it to ~/.local/bin/gh" {
    local home_dir="$BATS_TEST_TMPDIR/install-home"
    local stub_dir="$BATS_TEST_TMPDIR/install-stubs"
    mkdir -p "$home_dir" "$stub_dir"
    # The installer reloads the user manager when systemctl is present; stub it so
    # this case never touches the session's live systemd.
    printf '#!/usr/bin/env bash\nexit 0\n' > "$stub_dir/systemctl"
    chmod +x "$stub_dir/systemctl"
    # `sudo -n true` SUCCEEDS on this box (measured 2026-10-24), so without this stub the
    # installer's privileged block would really copy system units into /etc and enable
    # them — from a unit test. Stub it to fail, which takes the skip branch.
    printf '#!/usr/bin/env bash\nexit 1\n' > "$stub_dir/sudo"
    chmod +x "$stub_dir/sudo"

    # The temp HOME has no ~/.llm/host-profile, so without a pin install.sh falls back
    # to detection — which refuses on a box whose facts match no profile (the arm64 CI
    # runner reports arch=aarch64 cuda=0 render=1). Pin it, as the installer cases in
    # 74-host-profiles.bats do, so this case tests the gh link and not the runner.
    run env HOME="$home_dir" PATH="$stub_dir:$PATH" LLM_HOST_PROFILE="intel-xe-cuda" \
        bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]
    [ -L "$home_dir/.local/bin/gh" ]
    [ "$(readlink -f "$home_dir/.local/bin/gh")" = "$REPO_ROOT/bin/gh" ]
}
