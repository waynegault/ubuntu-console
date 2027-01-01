#!/usr/bin/env bats
# Module Version: 1
#   v1 (2027-01-01): the bench's --compare joins two TSVs.  Its first run matched a
#     quant build's baseline against its sibling's figure because the key was the model
#     name alone, and printed an inverted delta because the arguments were passed in the
#     order the caller typed them.  These cases pin the key and the sign.

# setup — one sandbox per case; a shared tmp dir let one case's TSV leak into the next.
setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    SANDBOX="$BATS_TEST_TMPDIR"
}

# write_tsv <path> <name> <size> <tps> [name size tps ...] — the bench TSV's real shape,
# header included, so a change to that header breaks this case rather than silently drifting.
write_tsv() {
    local _p="$1"; shift
    printf '#\tmodel\tsize\ttps\tnotes\tdriver\tcuda\tbuild\tarch\n' > "$_p"
    while (( $# >= 3 ))
    do
        printf '%s\t%s\t%s\t%s\t\t1.0\t13.5\tabc1234\tsm_121\n' "$#" "$1" "$2" "$3" >> "$_p"
        shift 3
    done
}

# compare <older> <newer> [band] — source only the comparator, then run it against the file
# passed as the FIRST positional after `_`.  `bash -c '…' _ a b` puts the script in $0, so
# $1 is the FIRST USER ARGUMENT and not the repo path: my first version passed the repo as
# _ and read $1 as it, which made sed look for `<tsv>/scripts/…` (caught by running the file).
compare() {
    local _repo="$REPO_ROOT"
    bash -c '
        repo="$1"; shift
        C_Reset=""; C_Success=""; C_Warning=""; C_Error=""; C_Dim=""; C_Text=""
        # __tac_info — the console info printer, reduced to its message so a case can grep.
        __tac_info() { printf "%s\n" "$2"; }
        eval "$(sed -n "/^_bench_short_path()/,/^}/p" "$repo/scripts/11e-llm-model.sh")"
        eval "$(sed -n "/^__bench_compare_rows()/,/^}$/p" "$repo/scripts/11e-llm-model.sh")"
        __bench_compare_rows "$1" "$2" "${3:-25}"
    ' _ "$_repo" "$@"
}

@test "compare: two quant builds of ONE model are not joined by name alone" {
    # Catches the measured failure: the Q6 and Q8 Glimmer rows share a name, so a
    # name-only key reported the Q8 row as +61% against the Q6 row's figure.
    write_tsv "$SANDBOX/old.tsv" "Glimmer" "24.6G" "20.3 tps" "Glimmer" "32.9G" "13.3 tps"
    write_tsv "$SANDBOX/new.tsv" "Glimmer" "24.6G" "20.1 tps" "Glimmer" "32.9G" "12.6 tps"
    run compare "$SANDBOX/old.tsv" "$SANDBOX/new.tsv"
    [ "$status" -eq 0 ]
    [[ "$output" == *"20.30 ->    20.10"* ]] \
        || { echo "Q6 row not compared against its own baseline: $output"; return 1; }
    [[ "$output" == *"13.30 ->    12.60"* ]] \
        || { echo "Q8 row not compared against its own baseline: $output"; return 1; }
    [[ "$output" != *"20.30 ->    12.60"* ]] \
        || { echo "a cross-quant join still happens: $output"; return 1; }
    [[ "$output" != *"MOVED"* ]] \
        || { echo "a sub-band move was flagged: $output"; return 1; }
}

@test "compare: a real drop beyond the band is flagged as a regression" {
    # Catches a comparator that stays silent, and one whose sign is inverted.
    write_tsv "$SANDBOX/old.tsv" "Nemotron" "67.1G" "10.7 tps"
    write_tsv "$SANDBOX/new.tsv" "Nemotron" "67.1G" "8.0 tps"
    run compare "$SANDBOX/old.tsv" "$SANDBOX/new.tsv"
    [[ "$output" == *"MOVED"* ]] || { echo "a -25% drop was not flagged: $output"; return 1; }
    [[ "$output" == *"down"* ]] || { echo "the direction is wrong: $output"; return 1; }
    [[ "$output" == *"REGRESSION: 1"* ]] || { echo "no regression line: $output"; return 1; }
}

@test "compare: an identical pair is all flat and flags nothing" {
    # Catches a comparator that manufactures a move from rounding or a bad join.
    write_tsv "$SANDBOX/a.tsv" "Llama" "0.8G" "212.8 tps" "Vicuna" "3.6G" "59.6 tps"
    run compare "$SANDBOX/a.tsv" "$SANDBOX/a.tsv"
    [[ "$output" == *"0 beyond the 25% band"* ]] \
        || { echo "an identical pair produced a move: $output"; return 1; }
    [[ "$output" != *"REGRESSION"* ]] || { echo "identical pair reported a regression: $output"; return 1; }
}

@test "compare: a widened band flags fewer, a tightened band flags more" {
    # Catches a band that is parsed but ignored.
    write_tsv "$SANDBOX/old.tsv" "M" "1G" "100.0 tps"
    write_tsv "$SANDBOX/new.tsv" "M" "1G" "80.0 tps"
    # 100 -> 80 is a 20% drop: inside a 25% band (0 flagged), outside a 10% one (1 flagged).
    run compare "$SANDBOX/old.tsv" "$SANDBOX/new.tsv" 25
    [[ "$output" == *"0 beyond"* ]] || { echo "20% drop flagged at band 25: $output"; return 1; }
    run compare "$SANDBOX/old.tsv" "$SANDBOX/new.tsv" 10
    [[ "$output" == *"1 beyond"* ]] || { echo "20% drop not flagged at band 10: $output"; return 1; }
    write_tsv "$SANDBOX/new.tsv" "M" "1G" "85.0 tps"
    run compare "$SANDBOX/old.tsv" "$SANDBOX/new.tsv" 25
    [[ "$output" == *"0 beyond"* ]] || { echo "15% drop flagged at band 25: $output"; return 1; }
    run compare "$SANDBOX/old.tsv" "$SANDBOX/new.tsv" 10
    [[ "$output" == *"1 beyond"* ]] || { echo "15% drop not flagged at band 10: $output"; return 1; }
}

@test "compare: a model absent from the newer run is GONE, never silently dropped" {
    # A row that stopped being measured is itself a finding, not an omission.
    write_tsv "$SANDBOX/old.tsv" "Kept" "1G" "50.0 tps" "Vanished" "2G" "30.0 tps"
    write_tsv "$SANDBOX/new.tsv" "Kept" "1G" "52.0 tps"
    run compare "$SANDBOX/old.tsv" "$SANDBOX/new.tsv"
    [[ "$output" == *"GONE"*"Vanished"* ]] || { echo "a dropped model was not named: $output"; return 1; }
}

@test "compare: an unreadable file is an error, not an empty comparison" {
    run compare "$SANDBOX/missing.tsv" "$SANDBOX/also-missing.tsv"
    [ "$status" -eq 1 ] || { echo "expected rc 1 for an unreadable file: $output"; return 1; }
    [[ "$output" == *"cannot read"* ]] || { echo "the unreadable file was not named: $output"; return 1; }
}
