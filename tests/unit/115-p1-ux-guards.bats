#!/usr/bin/env bats
# ==============================================================================
# P1 fixes 5-7 + UX guards (2026-12-23).
#
#   5. Claimed-success mutations check their rc: plugin hard-reset
#      fetch/reset (+ HEAD read-back), apt autoremove, cl's systemctl
#      reset-failed / npm cache verify, mkproj's git init. Failures are
#      INJECTED (dead origin, stubbed sudo/systemctl/npm/git) and the
#      success wording must not appear.
#   6. `model bench`/`model eval` restore LLM_BENCH_EVAL{,_ONLY} exactly,
#      unset state included, on success, failure, help and check exits.
#      These cases call the dispatcher DIRECTLY, not via `run`: a leaked
#      export is invisible across the subshell `run` forks.
#   7. Dispatcher guards: no-arg arms reject extras at rc 2, `model stop
#      --help` prints usage and stops nothing, unknown subcommands are
#      named with a did-you-mean at rc 2, `model list` rejects unknown
#      flags instead of silent human output.
#   S. Missing flag values error by name instead of hanging on shift 2
#      (serve, register-trained); unknown --flags never become the target
#      (register-trained/delete/archive); bin/so|xo|serve resolve tac-exec
#      beside themselves with the canonical checkout as fallback;
#      `model autotune --help` does not clear the shell's traps.
#
# Hermetic: engines and mutators are stubbed recorders or PATH stubs under
# $TMP; the only real git work is in throwaway repos under $TMP.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    TMP="$(mktemp -d)"
    export HOME="$TMP/home"; mkdir -p "$HOME"
    source "$REPO_ROOT/scripts/01-constants.sh"
    source "$REPO_ROOT/scripts/11a-llm-registry.sh"
    source "$REPO_ROOT/scripts/03-design-tokens.sh"
    source "$REPO_ROOT/scripts/05-ui-engine.sh"
    source "$REPO_ROOT/scripts/_startup-env.sh"
    source "$REPO_ROOT/scripts/prompt-sets.sh"
    source "$REPO_ROOT/scripts/11c-llm-server.sh"
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    source "$REPO_ROOT/scripts/11b-llm-autotune.sh"
    source "$REPO_ROOT/scripts/11e-llm-model.sh"
    source "$REPO_ROOT/scripts/11f-llm-runtime.sh"
    source "$REPO_ROOT/scripts/08-maintenance.sh"
    source "$REPO_ROOT/scripts/10-deployment.sh"
    export LLM_REGISTRY="$TMP/models.conf"
    export LLAMA_MODEL_DIR="$TMP/active"; mkdir -p "$LLAMA_MODEL_DIR"
    export LLM_STATE_DIR="$TMP/state"; mkdir -p "$LLM_STATE_DIR"
    export ACTIVE_LLM_FILE="$TMP/active_llm"
    export CALLS="$TMP/calls"; : > "$CALLS"
    unset LLM_BENCH_EVAL LLM_BENCH_EVAL_ONLY
    python3 - "$LLM_REGISTRY" <<'PY'
import sys
fields = [""] * 51
fields[0] = "1"; fields[1] = "Qwen 3B"; fields[2] = "qwen3b.gguf"
fields[3] = "1.0G"; fields[4] = "Q4/q8_0/q8_0"; fields[5] = "qwen2"
fields[6] = "999"; fields[7] = "32768"; fields[8] = "32768"
fields[14] = "llama_server"
with open(sys.argv[1], "w") as fh:
    fh.write("|".join(fields) + "\n")
PY
}

teardown() {
    trap - INT TERM EXIT
    rm -rf "$TMP"
}

# _stub_bench — record the eval env the bench engine would see.
_stub_bench() {
    __model_bench() {
        printf 'bench eval=%s only=%s args=%s\n' \
            "${LLM_BENCH_EVAL-<unset>}" "${LLM_BENCH_EVAL_ONLY-<unset>}" "$*" >> "$CALLS"
        return "${STUB_BENCH_RC:-0}"
    }
}

# ---------------------------------------------------------------------------
# Fix 5: claimed-success mutations
# ---------------------------------------------------------------------------

@test "fix5: plugin overwrite with a dead origin fails honestly, changes kept" {
    local repo="$TMP/plugin"
    git init -q "$repo"
    git -C "$repo" config user.email t@t; git -C "$repo" config user.name t
    echo one > "$repo/f.txt"; git -C "$repo" add .; git -C "$repo" commit -qm one
    git -C "$repo" remote add origin "$TMP/no-such-origin"
    echo local-change > "$repo/f.txt"
    run __update_plugin_prompt_changes "$repo" plugin "[plugin]" " M f.txt" <<< "2"
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"OVERWRITE FAILED - fetch failed"* ]]
    [[ "$output" != *"OVERWRITTEN"* ]]
    [[ "$(cat "$repo/f.txt")" == "local-change" ]]
}

@test "fix5: plugin overwrite against a real origin discards and reads back" {
    local src="$TMP/src" repo="$TMP/plugin2"
    git init -q "$src"
    git -C "$src" config user.email t@t; git -C "$src" config user.name t
    echo one > "$src/f.txt"; git -C "$src" add .; git -C "$src" commit -qm one
    git clone -q "$src" "$repo"
    echo local-change > "$repo/f.txt"
    run __update_plugin_prompt_changes "$repo" plugin "[plugin]" " M f.txt" <<< "2"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"OVERWRITTEN"* ]]
    [[ "$(cat "$repo/f.txt")" == "one" ]]
    [[ "$(git -C "$repo" rev-parse HEAD)" == "$(git -C "$repo" rev-parse origin/HEAD)" ]]
}

@test "fix5: failed apt autoremove is an error and sets no cooldown" {
    __check_cooldown() { return 0; }
    __set_cooldown() { printf 'cooldown %s\n' "$1" >> "$CALLS"; }
    apt() { printf "Listing... Done\npkg/stable 1.0 amd64 [upgradable]\n"; }
    sudo() { case "$*" in *autoremove*) return 1 ;; *) return 0 ;; esac; }
    local errs=0
    __up_apt_update 1000 1 errs > "$TMP/out" 2>&1
    [[ "$errs" -eq 1 ]]
    grep -q "AUTOREMOVE FAILED" "$TMP/out"
    ! grep -qx "cooldown apt" "$CALLS"
}

@test "fix5: successful apt run still reports updated and cools down" {
    __check_cooldown() { return 0; }
    __set_cooldown() { printf 'cooldown %s\n' "$1" >> "$CALLS"; }
    apt() { printf "Listing... Done\npkg/stable 1.0 amd64 [upgradable]\n"; }
    sudo() { return 0; }
    local errs=0
    __up_apt_update 1000 1 errs > "$TMP/out" 2>&1
    [[ "$errs" -eq 0 ]]
    grep -q "PACKAGES UPDATED" "$TMP/out"
    grep -qx "cooldown apt" "$CALLS"
}

# _cl_stubs <systemctl_rc> <npm_rc> — PATH stubs for every cl deep-clean tool.
_cl_stubs() {
    local dir="$TMP/stubbin"; mkdir -p "$dir"
    local tool
    for tool in sudo apt-get brew journalctl docker; do
        printf '#!/bin/bash\nexit 0\n' > "$dir/$tool"; chmod +x "$dir/$tool"
    done
    printf '#!/bin/bash\nexit %s\n' "$1" > "$dir/systemctl"; chmod +x "$dir/systemctl"
    printf '#!/bin/bash\nexit %s\n' "$2" > "$dir/npm"; chmod +x "$dir/npm"
    export PATH="$dir:$PATH"
}

@test "fix5: cl reports RESET FAILED / VERIFY FAILED and does not count them" {
    _cl_stubs 1 1
    run cl --yes
    [[ "$output" == *"RESET FAILED"* ]]
    [[ "$output" == *"VERIFY FAILED"* ]]
    [[ "$output" != *"[RESET]"* ]]
    [[ "$output" != *"[VERIFIED]"* ]]
    [[ "$output" == *"4 subsystems cleaned"* ]]
}

@test "fix5: cl success rows unchanged when reset and verify succeed" {
    _cl_stubs 0 0
    run cl --yes
    [[ "$output" == *"[RESET]"* ]]
    [[ "$output" == *"[VERIFIED]"* ]]
    [[ "$output" == *"6 subsystems cleaned"* ]]
}

@test "fix5: mkproj with a failing git init returns 1, no SUCCESS rows" {
    export TAC_PYTHON="$(command -v python3)"
    git() { return 1; }
    cd "$TMP"
    run mkproj demo1
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"GIT INIT FAILED"* ]]
    [[ "$output" != *"[SUCCESS]"* ]]
}

@test "fix5: mkproj success path unchanged when git init lands" {
    export TAC_PYTHON="$(command -v python3)"
    git() { mkdir -p .git; return 0; }
    uv() { mkdir -p .venv/bin; : > .venv/bin/activate; return 0; }
    cd "$TMP"
    run mkproj demo2
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"[SUCCESS]"* ]]
}

# ---------------------------------------------------------------------------
# Fix 6: bench/eval env leak
# ---------------------------------------------------------------------------

@test "fix6: bench --eval-only restores the unset env afterwards" {
    _stub_bench
    model bench --eval-only qwen > "$TMP/out" 2>&1
    [[ ! -v LLM_BENCH_EVAL ]]
    [[ ! -v LLM_BENCH_EVAL_ONLY ]]
    grep -qx "bench eval=1 only=1 args=qwen" "$CALLS"
}

@test "fix6: bench --no-eval restores preset env values afterwards" {
    _stub_bench
    export LLM_BENCH_EVAL=preset LLM_BENCH_EVAL_ONLY=keep
    model bench --no-eval qwen > "$TMP/out" 2>&1
    [[ "$LLM_BENCH_EVAL" == "preset" ]]
    [[ "$LLM_BENCH_EVAL_ONLY" == "keep" ]]
    grep -qx "bench eval=0 only=<unset> args=qwen" "$CALLS"
}

@test "fix6: bench failure still restores the env and keeps its rc" {
    _stub_bench
    local rc=0
    STUB_BENCH_RC=7 model bench --eval-only qwen > "$TMP/out" 2>&1 || rc=$?
    [[ "$rc" -eq 7 ]]
    [[ ! -v LLM_BENCH_EVAL ]]
    [[ ! -v LLM_BENCH_EVAL_ONLY ]]
}

@test "fix6: bench --help and --check exits restore the env" {
    _stub_bench
    model bench --eval-only --help > "$TMP/out" 2>&1
    grep -q "Usage: model bench" "$TMP/out"
    [[ ! -v LLM_BENCH_EVAL ]]
    [[ ! -v LLM_BENCH_EVAL_ONLY ]]
    export LLM_BENCH_LOCK_FILE="$TMP/no-lock"
    model bench --no-eval --check > "$TMP/out" 2>&1
    grep -q "IDLE" "$TMP/out"
    [[ ! -v LLM_BENCH_EVAL ]]
    [[ ! -v LLM_BENCH_EVAL_ONLY ]]
}

@test "fix6: model eval restores the env afterwards" {
    _stub_bench
    model eval qwen > "$TMP/out" 2>&1
    [[ ! -v LLM_BENCH_EVAL ]]
    [[ ! -v LLM_BENCH_EVAL_ONLY ]]
    grep -qx "bench eval=1 only=1 args=qwen" "$CALLS"
}

# ---------------------------------------------------------------------------
# Fix 7: dispatcher guards
# ---------------------------------------------------------------------------

@test "fix7: model stop --help prints usage and stops nothing" {
    __model_stop() { printf 'stopped\n' >> "$CALLS"; }
    run model stop --help
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Usage: model stop"* ]]
    [[ ! -s "$CALLS" ]]
}

@test "fix7: model stop with extras is rc 2; bare stop still stops" {
    __model_stop() { printf 'stopped\n' >> "$CALLS"; return 0; }
    run model stop now please
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"takes no arguments: now please"* ]]
    [[ ! -s "$CALLS" ]]
    run model stop
    [[ "$status" -eq 0 ]]
    grep -qx "stopped" "$CALLS"
}

@test "fix7: no-arg arms reject extras at rc 2 and answer --help at rc 0" {
    __llm_lanes_report() { printf 'lanes\n' >> "$CALLS"; }
    __model_recommend() { printf 'recommend\n' >> "$CALLS"; }
    __model_bench_latest() { printf 'bench-latest\n' >> "$CALLS"; }
    __model_bench_trend() { printf 'bench-trend\n' >> "$CALLS"; }
    __model_token_plan_quota() { printf 'quota\n' >> "$CALLS"; }
    local arm
    for arm in lanes recommend bench-latest bench-trend token-plan-quota tpq; do
        run model "$arm" extra
        [[ "$status" -eq 2 ]] || { echo "$arm extra rc=$status"; return 1; }
        [[ "$output" == *"takes no arguments: extra"* ]]
        run model "$arm" --help
        [[ "$status" -eq 0 ]] || { echo "$arm --help rc=$status"; return 1; }
        [[ "$output" == *"Usage: model $arm"* ]]
    done
    [[ ! -s "$CALLS" ]]
}

@test "fix7: unknown subcommand is named with did-you-mean at rc 2" {
    run model lst
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"unknown model subcommand: 'lst'"* ]]
    [[ "$output" == *"did you mean 'list'"* ]]
    run model bench-l
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"did you mean 'bench-latest'"* ]]
    run model frobnicate
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"unknown model subcommand: 'frobnicate'"* ]]
    [[ "$output" != *"did you mean"* ]]
}

@test "fix7: model with no args or --help is usage at rc 0" {
    run model
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Usage: model"* ]]
    run model --help
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Usage: model"* ]]
}

@test "fix7: model list rejects an unknown flag instead of human output" {
    run model list --bogus
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"unknown model list argument: '--bogus'"* ]]
    run model list --json
    [[ "$status" -eq 0 ]]
    [[ "$output" == *'"models"'* ]]
    # And it must PARSE: a literal backslash-newline inside the printf
    # format once made every row invalid JSON while this substring
    # check stayed green (measured 2026-12-29 on ASUS).
    python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); assert d["models"][0]["gpu_layers"] == 999' <<< "$output" \
        || { echo "model list --json does not parse: $output"; return 1; }
    run model list --help
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Usage: model list"* ]]
}

@test "fix7: suggest-arm distances" {
    [[ "$(__model_edit_distance kitten sitting)" == "3" ]]
    [[ "$(__model_suggest_arm stopp)" == "stop" ]]
    [[ "$(__model_suggest_arm autotun)" == "autotune" ]]
    [[ -z "$(__model_suggest_arm xyzzy)" ]]
}

# ---------------------------------------------------------------------------
# S guards
# ---------------------------------------------------------------------------

@test "guard: serve with a missing flag value errors by name, no hang" {
    export -f serve
    export C_Error C_Dim C_Reset
    run timeout 5 bash -c 'serve --ctx-size'
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"Missing value: '--ctx-size'"* ]]
    run timeout 5 bash -c 'serve --idle-timeout'
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"Missing value: '--idle-timeout'"* ]]
}

@test "guard: serve --help is rc 0 and an unknown option is rc 2" {
    run serve --help
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Usage: serve"* ]]
    run serve --bogus
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"Unknown option: '--bogus'"* ]]
}

@test "guard: no-arg serve refuses to silently swap loaded for default" {
    # Row 1 is the fixture row; add row 2 as the default, load row 1.
    python3 - "$LLM_REGISTRY" <<'PY'
import sys
fields = [""] * 51
fields[0] = "2"; fields[1] = "Other 3B"; fields[2] = "other3b.gguf"
fields[3] = "1.0G"; fields[4] = "Q4/q8_0/q8_0"; fields[5] = "qwen2"
fields[6] = "999"; fields[7] = "32768"; fields[8] = "32768"
fields[14] = "llama_server"
with open(sys.argv[1], "a") as fh:
    fh.write("|".join(fields) + "\n")
PY
    export LLM_DEFAULT_FILE="$TMP/default_model.conf"
    printf '%s\n' "other3b.gguf" > "$LLM_DEFAULT_FILE"
    printf '%s\n' "qwen3b.gguf" > "$ACTIVE_LLM_FILE"
    model() { printf 'model %s\n' "$*" >> "$CALLS"; }
    run serve
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"loaded #1 Qwen 3B != default #2"* ]]
    [[ "$output" == *"serve 2"* ]]
    [[ ! -s "$CALLS" ]]
    # Explicit row still swaps; the stated opt-in restores the old route.
    run serve 2
    [[ "$status" -eq 0 ]]
    grep -qx "model use 2" "$CALLS"
    TAC_SERVE_ALLOW_DEFAULT_SWAP=1 run serve
    [[ "$status" -eq 0 ]]
    # Loaded == default: no-arg serve proceeds.
    printf '%s\n' "other3b.gguf" > "$ACTIVE_LLM_FILE"
    run serve
    [[ "$status" -eq 0 ]]
}

@test "guard: register-trained missing value errors by name, no hang" {
    export -f __model_register_trained __tac_info
    export C_Error C_Dim C_Reset C_Warning C_Success C_Highlight
    run timeout 5 bash -c '__model_register_trained file.gguf --benchmark'
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"register-trained --benchmark needs a value"* ]]
}

@test "guard: unknown --flags never become the register/delete/archive target" {
    run model register-trained --bogus file.gguf
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"unknown register-trained option: '--bogus'"* ]]
    run model register-trained a.gguf b.gguf
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"takes one file"* ]]
    run model delete --bogus 1
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"unknown model delete option: '--bogus'"* ]]
    run model archive --bogus 1
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"unknown model archive option: '--bogus'"* ]]
    run model delete 1 2
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"takes one number"* ]]
    run model delete --help
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Usage: model delete"* ]]
}

@test "guard: bin wrappers resolve tac-exec beside themselves, else canonical" {
    mkdir -p "$TMP/wrap/bin" "$TMP/home/github-wsl/ubuntu-console/bin" "$TMP/alone"
    cp "$REPO_ROOT/bin/so" "$REPO_ROOT/bin/xo" "$REPO_ROOT/bin/serve" "$TMP/wrap/bin/"
    printf '#!/bin/bash\necho "sibling:$*"\n' > "$TMP/wrap/bin/tac-exec"
    printf '#!/bin/bash\necho "canonical:$*"\n' \
        > "$TMP/home/github-wsl/ubuntu-console/bin/tac-exec"
    chmod +x "$TMP/wrap/bin/tac-exec" "$TMP/home/github-wsl/ubuntu-console/bin/tac-exec"
    run "$TMP/wrap/bin/so" a b
    [[ "$output" == "sibling:so a b" ]]
    run "$TMP/wrap/bin/serve" --ctx-size 5
    [[ "$output" == "sibling:serve --ctx-size 5" ]]
    cp "$REPO_ROOT/bin/xo" "$TMP/alone/"
    run env HOME="$TMP/home" "$TMP/alone/xo" c
    [[ "$output" == "canonical:xo c" ]]
}

@test "guard: model autotune --help keeps the shell traps; a run clears them" {
    __model_autotune_help() { printf 'autotune-help\n' >> "$CALLS"; }
    __model_autotune_clean_room() { printf 'clean-room %s\n' "$*" >> "$CALLS"; return 0; }
    _tac_retired_reason() { return 1; }
    trap 'echo trapped' TERM
    model autotune --help > "$TMP/out" 2>&1
    grep -qx "autotune-help" "$CALLS"
    [[ "$(trap -p TERM)" == *"echo trapped"* ]]
    model autotune qwen > "$TMP/out" 2>&1
    grep -qx "clean-room qwen" "$CALLS"
    [[ -z "$(trap -p TERM)" ]]
}

@test "fix5: cl does not count thumbnail/trash steps whose rm refused" {
    _cl_stubs 0 0
    # Empty dirs: the read-back passes, so the summary prints and the
    # count is observable.  rm refuses only the two deletion paths.
    mkdir -p "$HOME/.cache/thumbnails" "$HOME/.local/share/Trash/files" \
        "$HOME/.local/share/Trash/info"
    rm() {
        case "$*" in
            *thumbnails*|*Trash*) return 1 ;;
            *) command rm "$@" ;;
        esac
    }
    run cl --yes
    [[ "$output" == *"NOT CLEARED - rm refused"* ]] \
        || { echo "thumbnail refusal not named: $output"; return 1; }
    [[ "$output" == *"NOT EMPTIED - rm refused"* ]] \
        || { echo "trash refusal not named: $output"; return 1; }
    # 4 tool steps + reset + verify = 6; the two refused deletions
    # must not inflate it to 8.
    [[ "$output" == *"6 subsystems cleaned"* ]] \
        || { echo "refused deletions were counted as cleaned: $output"; return 1; }
}

@test "evidence honesty: bench diff unmeasured, doctor divergence, image json, gpu-busy bounds" {
    grep -q "UNMEASURED" "$REPO_ROOT/scripts/11g-llm-bench.sh"
    grep -q "Coverage" "$REPO_ROOT/scripts/11g-llm-bench.sh"
    grep -q "active_default_diverge" "$REPO_ROOT/scripts/11e-llm-model.sh"
    grep -q "meas_state=\"image" "$REPO_ROOT/scripts/11e-llm-model.sh"
    grep -q "_smi() { timeout" "$REPO_ROOT/bin/gpu-busy.sh"
    ! grep -qE "\\$\(nvidia-smi --query" "$REPO_ROOT/bin/gpu-busy.sh"
}
