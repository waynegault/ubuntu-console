# shellcheck shell=bash
# ─── Module: 05-ui-engine ───────────────────────────────────────────────────────
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# TACTICAL_PROFILE_VERSION auto-computes from the sum of all module versions.
# Module Version: 10
#   v10 (2026-12-28): rename 12 mixedCase locals to snake_case (§18.3 4.3.6).
#   v9 (2026-12-22): classified 2 silent swallows.
# ==============================================================================
# 5. UI HELPER ENGINE
# ==============================================================================
# @modular-section: ui-engine
# @depends: constants, design-tokens
# @depended-on-by: telemetry (§7), maintenance (§8), openclaw (§9),
#   deployment (§10), llm-manager (§11), dashboard (§12)
# @exports: __strip_ansi, __tac_header, __tac_footer, __tac_divider, __tac_info,
#   __tac_line, __fRow, __hSection, __hRow, __show_header, clear_tactical,
#   __vsc_open, __save_nullglob, __restore_nullglob, __require_openclaw, __usage
#
# All __tac_* functions render box-drawn UI elements using the UIWidth constant.
# They use printf -v for padding generation (no subshells / no seq) for speed.
# Helper functions (__fRow, __hRow, __hSection) are defined here to keep all
# UI primitives in one section. They are prefixed with __ to signal "internal".
#
# DIVIDER STYLES (intentional distinction):
#   ╠═══╣  Frame-level break (double-line) — __tac_header open, dashboard blocks
#   ╟───╢  Within-section divider (single-line) — __tac_divider(), used in up()

# ---------------------------------------------------------------------------
# __threshold_color — Return a color token based on standard thresholds.
# Usage: local color; color=$(__threshold_color <value>)
#   >90 = C_Error (red), >75 = C_Warning (yellow), else = C_Success (green)
#   Deduplicates the repeated threshold pattern (dashboard, sysinfo, gpu-status).
# ---------------------------------------------------------------------------
function __threshold_color() {
    local val=$1
    if (( val > 90 ))
    then
        echo "$C_Error"
    elif (( val > 75 ))
    then
        echo "$C_Warning"
    else
        echo "$C_Success"
    fi
}

# ---------------------------------------------------------------------------
# __vsc_open — Open a file in VS Code with lazy-resolved path.
# Usage: __vsc_open <filepath> [confirmation_message]
# Deduplicates the repeated __resolve_vscode_bin + "$VSCODE_BIN" pattern
# used by oedit, llmconf, oclogs, occonf, mlogs, and any future wrappers.
#
# Read Mode: If TAC_READ_MODE=1 is set, outputs file content instead of
# opening VS Code (for AI agents like Hal).
# ---------------------------------------------------------------------------
function __vsc_open() {
    local target="$1"
    local msg="${2:-VS Code opened...}"

    # Read mode: output file content instead of opening VS Code
    if [[ "${TAC_READ_MODE:-}" == "1" ]]
    then
        if [[ -f "$target" ]]
        then
            printf '%s\n' "=== $target ==="
            cat "$target"
        else
            __tac_info "File" "[NOT FOUND: $target]" "$C_Error"
            return 1
        fi
        return 0
    fi

    __resolve_vscode_bin
    if [[ -z "${VSCODE_BIN:-}" || ! -x "$VSCODE_BIN" ]]
    then
        __tac_info "VS Code" "[NOT FOUND]" "$C_Error"
        return 1
    fi
    "$VSCODE_BIN" "$target"
    printf '%s\n' "$msg"
}

# ---------------------------------------------------------------------------
# __save_nullglob / __restore_nullglob — Save and restore the nullglob state.
# Deduplicates the repeated pattern across __cleanup_temps, logtrim,
# oc-cache-clear, and any future glob-dependent loops.
# Usage:
#   __save_nullglob
#   shopt -s nullglob
#   ... loop ...
#   __restore_nullglob
# ---------------------------------------------------------------------------
function __save_nullglob() {
    __tac_had_nullglob=0
    if shopt -q nullglob
    then
        __tac_had_nullglob=1
    fi
    shopt -s nullglob
}

# __restore_nullglob — Undo nullglob set by __save_nullglob.
function __restore_nullglob() {
    if (( ! __tac_had_nullglob ))
    then
        shopt -u nullglob
    fi
}

# ---------------------------------------------------------------------------
# __require_command — Verify a command is installed.
# Usage: __require_command <command_name>
# Prints an error and returns 1 if missing. Deduplicates the repeated
# `command -v X >/dev/null 2>&1` pattern across multiple modules.
# ---------------------------------------------------------------------------
function __require_command() {
    local _cmd="$1"
    if ! command -v "$_cmd" >/dev/null 2>&1
    then
        __tac_info "$_cmd" "[NOT INSTALLED]" "$C_Error"
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __require_openclaw — Verify openclaw CLI is installed AND functional.
# Prints an error and returns 1 if missing. Uses __TAC_OPENCLAW_OK which is
# set at profile load time by 09-openclaw.sh after a functional check.
# ---------------------------------------------------------------------------
function __require_openclaw() {
    if [[ "$__TAC_OPENCLAW_OK" != "1" ]]
    then
        __tac_info "OpenClaw CLI" "[NOT INSTALLED]" "$C_Error"
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __usage — Print a formatted usage-hint line using design tokens.
# Usage: __usage "oc-config get <key> | set <key> <value> | unset <key>"
# Deduplicates the repeated  echo -e "${C_Dim}Usage:..."  pattern.
# ---------------------------------------------------------------------------
function __usage() {
    printf '%s%sUsage:%s %s\n' "$C_Dim" "" "$C_Reset" "$1"
}

# ---------------------------------------------------------------------------
# __strip_ansi — Strip ANSI escape codes from a string (pure bash, zero forks).
# Usage: __strip_ansi "string_with_colors" result_var
#   Sets the named variable to the stripped text using bash regex only.
#   No subshells, no sed — critical for dashboard render speed (called 20+ times).
#
# Regex breakdown: $'\e\['[0-9\;]*[mK]
#   $'\e\['  — ESC + literal [ (the CSI introducer)
#   [0-9\;]* — zero or more digits/semicolons (SGR parameters)
#   [mK]     — the terminator: 'm' for colours, 'K' for erase-line
#
# Trade-off (I1): The while-loop + global substitution is O(n²) worst-case for
# strings with many distinct escape sequences, but in practice dashboard values
# have at most 2-3 distinct sequences so this is faster than forking to sed.
#
# Bash version note: The regex-in-while pattern works around a bash 5.0-5.2
# quirk where ${var//pattern/replacement} with a regex pattern stored in a
# variable does not correctly match ANSI sequences. Using [[ =~ ]] in a loop
# with BASH_REMATCH is more reliable across bash versions.
# See: https://github.com/bminor/bash/blob/master/patchlevel.h (PATCHLEVEL 17+)
#
# Security (S3): Validates varname to prevent indirect variable injection.
#   - Must be non-empty
#   - Must start with letter or underscore
#   - Must contain only alphanumeric and underscore
#   - Max 64 characters (prevents DoS via long variable names)
#   - Must not be a bash reserved word
# ---------------------------------------------------------------------------
function __strip_ansi() {
    local input="$1" varname="$2" tmp
    # Safety: validate varname is a legal bash identifier (S3 — prevents
    # indirect variable injection if callers ever pass untrusted data).

    # Reject empty or missing varname
    if [[ -z "$varname" ]]
    then
        return 1
    fi

    # Reject excessively long variable names (DoS prevention)
    if [[ ${#varname} -gt 64 ]]
    then
        return 1
    fi

    # Reject bash reserved words to prevent shadowing attacks
    case "$varname" in
        if|then|else|elif|fi|case|'esac'|for|while|until|do|done|in|function|\
        select|time|coproc|return|exit|break|continue|local|declare|\
        typeset|readonly|export|unset|shift|getopts|eval|exec|trap|\
        wait|kill|bg|fg|jobs|disown|suspend|logout|hash|pwd|cd|pushd|popd|\
        dirs|set|shopt|umask|alias|unalias|bind|builtin|caller|\
        command|compgen|complete|compopt|echo|enable|help|let|mapfile|\
        printf|read|readarray|source|type|ulimit|fc|history|times)
            return 1
            ;;
        *) ;;
    esac

    # Validate format: must start with letter or underscore, contain only
    # alphanumeric and underscore
    if [[ ! "$varname" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]
    then
        return 1
    fi

    # Regex stored in a variable to avoid bash 5.x $'...' serialisation quirk
    # where declare -f adds a spurious backslash before '[' in the ANSI token.
    local _ansi_re=$'\e\[[0-9;]*[mK]'
    tmp="$input"
    while [[ "$tmp" =~ $_ansi_re ]]
    do
        tmp="${tmp//${BASH_REMATCH[0]}/}"
    done

    # Safety: if input was non-empty but result is empty, input was all ANSI
    # codes — this could indicate malformed escape sequences or an attack
    if [[ -n "$input" && -z "$tmp" ]]
    then
        return 1
    fi

    printf -v "$varname" '%s' "$tmp"
}

# ---------------------------------------------------------------------------
# __tac_header — Render a 3-row box header: ╔═╗ / ║ title ║ / ╚═╝ or ╠═╣.
# Usage: __tac_header "TITLE" [open|closed] [version]
#   open   → bottom is ╠═╣ (more content follows inside the box)
#   closed → bottom is ╚═╝ (standalone header)
# ---------------------------------------------------------------------------
function __tac_header() {
    local title="$1"
    local style="${2:-closed}"
    local version="${3:-}"

    local inner_width=$((UIWidth - 2))
    local line
    printf -v line '%*s' "$inner_width" ''
    line="${line// /$BOX_H}"

    printf "%s%s%s%s%s\n" "$C_BoxBg" "$BOX_TL" "$line" "$BOX_TR" "$C_Reset"

    if [[ -n "$version" ]]
    then
        # Three-column layout: Bash version (grey) | title (highlight) | version (grey)
        local left_text=" Bash v${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}"
        local center_text="${title}"
        local right_text="v${version}"

        local center_start=$(( (inner_width - ${#center_text}) / 2 ))
        local gap1=$(( center_start - ${#left_text} ))
        local gap2=$(( inner_width - center_start - ${#center_text} - ${#right_text} ))

        local pad1=""; (( gap1 > 0 )) && printf -v pad1 '%*s' "$gap1" ""
        local pad2=""; (( gap2 > 0 )) && printf -v pad2 '%*s' "$gap2" ""

        # Static formats only: the colour/glyph variables are passed as %s
        # arguments instead of being interpolated into the format string, so a
        # stray `%` in one of them can never be re-read as a conversion.  Same
        # byte sequence as the single-format version this replaces, and SC2059
        # no longer fires for this file.
        printf '%s%s%s%s' "$C_BoxBg" "$BOX_V" "$C_Reset" "$C_Dim"
        printf '%s%s%s%s' "$left_text" "$C_Reset" "$pad1" "$C_Highlight"
        printf '%s%s%s%s' "$center_text" "$C_Reset" "$pad2" "$C_Dim"
        printf '%s%s%s%s%s\n' "$right_text" "$C_Reset" "$C_BoxBg" "$BOX_V" "$C_Reset"
    else
        # Centred title only
        local display_text="- ${title} -"
        local pad_left=$(( (inner_width - ${#display_text}) / 2 ))
        local pad_right=$(( inner_width - ${#display_text} - pad_left ))
        local lpad="" rpad=""
        (( pad_left  > 0 )) && printf -v lpad  '%*s' "$pad_left"  ""
        (( pad_right > 0 )) && printf -v rpad '%*s' "$pad_right" ""

        printf "${C_BoxBg}${BOX_V}${C_Reset}%s${C_Highlight}%s${C_Reset}%s${C_BoxBg}${BOX_V}${C_Reset}\n" \
            "$lpad" "$display_text" "$rpad"
    fi

    if [[ "$style" == "open" ]]
    then
        printf "%s%s%s%s%s\n" "$C_BoxBg" "$BOX_LM" "$line" "$BOX_RM" "$C_Reset"
    elif [[ "$style" == "closed" ]]
    then
        printf "%s%s%s%s%s\n" "$C_BoxBg" "$BOX_BL" "$line" "$BOX_BR" "$C_Reset"
    fi
}

# ---------------------------------------------------------------------------
# __tac_footer — Render the closing bottom border of a box.
# ---------------------------------------------------------------------------
function __tac_footer() {
    local inner_width=$((UIWidth - 2))
    local line; printf -v line '%*s' "$inner_width" ''; line="${line// /${BOX_H}}"
    printf "%s%s%s%s%s\n" "$C_BoxBg" "$BOX_BL" "$line" "$BOX_BR" "$C_Reset"
}

# ---------------------------------------------------------------------------
# __tac_divider — Render a single-line horizontal divider within a box.
# ---------------------------------------------------------------------------
function __tac_divider() {
    local inner_width=$((UIWidth - 2))
    local line; printf -v line '%*s' "$inner_width" ''; line="${line// /$BOX_SL}"
    printf "%s%s%s%s%s\n" "$C_BoxBg" "$BOX_SLC" "$line" "$BOX_SRC" "$C_Reset"
}

# ---------------------------------------------------------------------------
# __tac_info — Borderless status line for quick command feedback.
# Usage: __tac_info "Label" "[STATUS]" "$C_Color"
# ---------------------------------------------------------------------------
function __tac_info() {
    local label="$1" status="$2" color="${3:-$C_Text}"
    local clean_label; __strip_ansi "$label" clean_label
    local clean_status; __strip_ansi "$status" clean_status
    local pad_len=$(( UIWidth - ${#clean_label} - ${#clean_status} ))
    (( pad_len < 1 )) && pad_len=1
    local pad; printf -v pad '%*s' "$pad_len" ""
    printf "${C_Dim}%b${C_Reset}%s${color}%b${C_Reset}\n" "$label" "$pad" "$status"
}

# ---------------------------------------------------------------------------
# __tac_line — Render a bordered row with action text and right-aligned status.
# Usage: __tac_line "Action text" "[STATUS]" "$C_Color"
# Inner text area = UIWidth - 4 (borders + 1-space padding each side).
# Truncates action text if it exceeds available space to prevent border overflow.
# ---------------------------------------------------------------------------
function __tac_line() {
    local action="$1" status="$2" color="${3:-$C_Text}"
    local inner_text=$(( UIWidth - 4 ))  # borders + 1-space padding each side
    local clean_action; __strip_ansi "$action" clean_action
    local clean_status; __strip_ansi "$status" clean_status

    local content_len=$(( ${#clean_action} + ${#clean_status} ))

    # Truncate action text if content exceeds available space
    if (( content_len > inner_text ))
    then
        local max_action=$(( inner_text - ${#clean_status} - 3 ))
        if (( max_action > 0 ))
        then
            action="${action:0:$((max_action))}..."
            clean_action="${clean_action:0:$((max_action))}..."
            content_len=$(( ${#clean_action} + ${#clean_status} ))
        fi
    fi

    local pad_length=$(( inner_text - content_len ))
    (( pad_length < 1 )) && pad_length=1

    local padding; printf -v padding '%*s' "$pad_length" ""
    printf "%s" "${C_BoxBg}${BOX_V}${C_Reset} "
    printf "%b" "$action"
    printf "%s" "$padding"
    printf "%s" "$color"
    printf "%s" "$status"
    printf "%s\n" " ${C_Reset}${C_BoxBg}${BOX_V}${C_Reset}"
}

# ---------------------------------------------------------------------------
# __fRow — Dashboard row: "LABEL      :: value" inside box borders.
# Truncates values to prevent border overflow.
# Layout: 2 indent + 12 label + 4 " :: " + val_width + border = UIWidth
# val_width = UIWidth - 20  (the 20 comes from: 2 borders + 2 indent + 12 label + 4 separator)
# Usage: __fRow "LABEL" "value" "$C_Color"
# ---------------------------------------------------------------------------
function __fRow() {
    local label="$1"
    local val="$2"
    local color="${3:-$C_Text}"
    local val_width=$(( UIWidth - 20 ))  # 2 indent + 12 label + 4 sep + 2 borders
    # Strip ANSI codes to measure visible length
    local clean_val; __strip_ansi "$val" clean_val
    # Primary truncation: cap at val_width visible chars
    if (( ${#clean_val} > val_width ))
    then
        clean_val="${clean_val:0:$((val_width - 3))}..."
        val="$clean_val"
    fi
    local label_pad=$(( 12 - ${#label} ))
    local val_pad=$(( val_width - ${#clean_val} ))
    # Belt-and-suspenders guard — should never trigger after primary truncation.
    # Kept as a defensive safety net: if __strip_ansi miscounts (e.g., partial
    # escape sequences), this prevents printf from overflowing the box border.
    if (( val_pad < 0 ))
    then
        val="${val:0:$((${#val} + val_pad - 3))}..."
        clean_val="${clean_val:0:$((${#clean_val} + val_pad))}..."
        val_pad=0
    fi

    local l_pad_str=""; (( label_pad > 0 )) && printf -v l_pad_str '%*s' "$label_pad" ""
    local v_pad_str=""; (( val_pad  > 0 )) && printf -v v_pad_str '%*s' "$val_pad"  ""

    printf '%s' "${C_BoxBg}${BOX_V}${C_Reset}"
    printf "  ${C_Dim}%s%s :: ${C_Reset}" "$label" "$l_pad_str"
    if [[ -n "$color" ]]; then
        printf "%s%s%s" "$color" "$val" "$C_Reset"
    else
        printf "%s" "$val"
    fi
    printf "%s${C_BoxBg}${BOX_V}${C_Reset}\n" "$v_pad_str"
}

# ---------------------------------------------------------------------------
# __hSection — Help index section header (centred, double-line border).
# Usage: __hSection "SECTION TITLE"
# ---------------------------------------------------------------------------
function __hSection() {
    local title="$1"
    local inner_width=$((UIWidth - 2))
    local sep; printf -v sep '%*s' "$inner_width" ''; sep="${sep// /${BOX_H}}"
    local pad_left=$(( (inner_width - ${#title}) / 2 ))
    local pad_right=$(( inner_width - ${#title} - pad_left ))

    local left_space=""; (( pad_left  > 0 )) && printf -v left_space  '%*s' "$pad_left"  ""
    local right_space=""; (( pad_right > 0 )) && printf -v right_space '%*s' "$pad_right" ""

    printf "%s%s%s%s%s\n" "$C_BoxBg" "$BOX_LM" "$sep" "$BOX_RM" "$C_Reset"
    printf "${C_BoxBg}${BOX_V}${C_Reset}${C_Warning}%s%s%s${C_Reset}${C_BoxBg}${BOX_V}${C_Reset}\n" \
        "$left_space" "$title" "$right_space"
}

# ---------------------------------------------------------------------------
# __hRow — Help index row renderer with safe wrapping for long command/help text.
# Layout derived from UIWidth: cmd_width=22, desc_width = UIWidth - 25.
# Usage: __hRow "command" "Description of what it does"
# ---------------------------------------------------------------------------
function __hRow() {
    local cmd="${1:-}"
    local desc="${2:-}"
    local cmd_width=22
    local indent=$(( cmd_width + 3 ))
    local desc_width=$(( UIWidth - indent - 2 ))
    local indent_str; printf -v indent_str '%*s' "$((indent))" ""

    if (( ${#cmd} > cmd_width )); then
        # Long command: show on its own line, full desc below
        local cmd_pad=$(( desc_width + indent - ${#cmd} - 2 ))
        local cmd_pad_str=""
        (( cmd_pad > 0 )) && printf -v cmd_pad_str '%*s' "$cmd_pad" ""
        printf "%s%s%s%s%s\n" \
            "${C_BoxBg}${BOX_V}  " \
            "${C_Highlight}" "$cmd" \
            "$cmd_pad_str" \
            "${C_BoxBg}${BOX_V}${C_Reset}"
        local remaining="$desc"
    else
        # Short command: show cmd + start of desc on same line
        local cmd_pad=$(( cmd_width - ${#cmd} ))
        local cmd_pad_str=""
        (( cmd_pad > 0 )) && printf -v cmd_pad_str '%*s' "$cmd_pad" ""
        local line1="${desc:0:$desc_width}"
        local line1_pad=$(( desc_width - ${#line1} ))
        local line1_pad_str=""
        (( line1_pad > 0 )) && printf -v line1_pad_str '%*s' "$line1_pad" ""
        printf "%s%s%s%s%s %s%s%s\n" \
            "${C_BoxBg}${BOX_V}  " \
            "${C_Highlight}" "$cmd" \
            "${C_Text}" "$cmd_pad_str" "$line1" \
            "$line1_pad_str" \
            "${C_BoxBg}${BOX_V}${C_Reset}"
        local remaining="${desc:desc_width}"
    fi

    # Continuation lines for long descriptions
    if [[ -n "$remaining" ]]; then
        while [[ -n "$remaining" ]]; do
            local chunk="${remaining:0:$desc_width}"
            local pad=$(( desc_width - ${#chunk} ))
            local pad_str=""
            (( pad > 0 )) && printf -v pad_str '%*s' "$pad" ""
            printf "%s%s%s%s%s%s\n" \
                "${C_BoxBg}${BOX_V}${C_Reset}" \
                "$indent_str" \
                "${C_Text}" "$chunk" \
                "$pad_str" \
                "${C_BoxBg}${BOX_V}${C_Reset}"
            remaining="${remaining:desc_width}"
            if [[ -n "$remaining" ]]; then continue; else break; fi
        done
    fi
}

# ---------------------------------------------------------------------------
# __show_header — Display the oneliner startup banner.
# ---------------------------------------------------------------------------
function __show_header() {
    local inner_width=$((UIWidth - 2))
    local line; printf -v line '%*s' "$inner_width" ''; line="${line// /$BOX_H}"

    local left_text=" Bash v${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}"
    local center_text="- Wayne's Ubuntu Terminal -"

    # Ensure `TACTICAL_PROFILE_VERSION` is exported so other tools/tests
    # relying on its presence see a sensible value when this module is
    # sourced standalone. Prefer the module's comment version, then
    # the loader version, finally '0.0'. Do not override an existing value.
    if [[ -z "${TACTICAL_PROFILE_VERSION:-}" ]]; then
        local _src="${BASH_SOURCE[0]:-$0}"
        local _mod_ver
        # swallow-ok: a source with no Module Version line leaves _mod_ver empty, and the numeric test below simply takes the fallback branch
        _mod_ver=$(grep -m1 '^# Module Version:' "$_src" 2>/dev/null | awk '{print $NF}')
        if [[ "$_mod_ver" =~ ^[0-9]+$ ]]; then
            export TACTICAL_PROFILE_VERSION="${_TAC_LOADER_VERSION:-0}.${_mod_ver}"
        else
            export TACTICAL_PROFILE_VERSION="${_TAC_LOADER_VERSION:-0}.0"
        fi
        unset _src _mod_ver
    fi

    # Right-hand version: prefer global profile version, else fall back to
    # the module's declared "Module Version" comment in this file, then
    # to the loader version, finally 'unknown'. Ensures the header shows a
    # useful version even when running modules standalone.
    local right_text=""
    if [[ -n "${TACTICAL_PROFILE_VERSION:-}" ]]; then
        right_text="v${TACTICAL_PROFILE_VERSION} "
    else
        local _src="${BASH_SOURCE[0]:-$0}"
        local _mod_ver
        # swallow-ok: a source with no Module Version line leaves _mod_ver empty, and the numeric test below simply takes the fallback branch
        _mod_ver=$(grep -m1 '^# Module Version:' "$_src" 2>/dev/null | awk '{print $NF}')
        if [[ "$_mod_ver" =~ ^[0-9]+$ ]]; then
            right_text="v${_mod_ver} "
        else
            right_text="v${_TAC_LOADER_VERSION:-unknown} "
        fi
        unset _src _mod_ver
    fi

    local center_start=$(( (inner_width - ${#center_text}) / 2 ))
    local gap1=$(( center_start - ${#left_text} ))
    local gap2=$(( inner_width - center_start - ${#center_text} - ${#right_text} ))

    local pad1=""; (( gap1 > 0 )) && printf -v pad1 '%*s' "$gap1" ""
    local pad2=""; (( gap2 > 0 )) && printf -v pad2 '%*s' "$gap2" ""

    printf "%s%s%s%s%s\n" "$C_BoxBg" "$BOX_TL" "$line" "$BOX_TR" "$C_Reset"
    # Static formats only — see the note on the banner header above.
    printf '%s%s%s%s' "$C_BoxBg" "$BOX_V" "$C_Reset" "$C_Dim"
    printf '%s%s%s%s' "$left_text" "$C_Reset" "$pad1" "$C_Highlight"
    printf '%s%s%s%s' "$center_text" "$C_Reset" "$pad2" "$C_Dim"
    printf '%s%s%s%s%s\n' "$right_text" "$C_Reset" "$C_BoxBg" "$BOX_V" "$C_Reset"
    printf "%s%s%s%s%s\n" "$C_BoxBg" "$BOX_BL" "$line" "$BOX_BR" "$C_Reset"
}

# ---------------------------------------------------------------------------
# clear_tactical — Clear screen and redraw the startup banner.
# ---------------------------------------------------------------------------
function clear_tactical() {
    command clear
    __show_header
}


# end of file

# end of file marker
