#!/usr/bin/env bash
# Discover new releases of all discoverable tools, DISCOVER_JOBS (default 3) at a time, commit each update and push
# it at once. Every check runs in its own git worktree, so a failure never touches another check's records (each
# tool has its own artifact table). Prints one line per check; failed checks' logs follow in collapsed groups. Writes updated releases and the slowest checks to
# GITHUB_STEP_SUMMARY when set. DISCOVER_TOOLS overrides the tool list (for testing).
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."

jobs=${DISCOVER_JOBS:-3}
[[ $jobs =~ ^[1-9][0-9]*$ ]] || { echo "Invalid DISCOVER_JOBS: $jobs" >&2; exit 2; }
git config user.name 'github-actions[bot]'
git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
base=$(git rev-parse HEAD)
work=$(mktemp -d)
results=$work/results     # SECONDS|TOOL|STATUS|VERSION per finished check
: > "$results"
failed=0
declare -A check_pid=()

# Kill PID and all of its descendants.
kill_tree() {
    local child
    for child in $(pgrep -P "$1" || true); do kill_tree "$child"; done
    kill "$1" 2> /dev/null || true
}

write_summary() {
    [[ ${GITHUB_STEP_SUMMARY:-} ]] || return 0
    {
        echo '## Updated releases'
        echo
        if awk -F'|' '$3 == "updated" {found = 1} END {exit !found}' "$results"; then
            echo '| Tool | Version |'
            echo '| --- | --- |'
            awk -F'|' '$3 == "updated" {print "| " $2 " | " $4 " |"}' "$results" | sort
        else
            echo 'None.'
        fi
        echo
        echo '## Slowest checks'
        echo
        echo '| Tool | Time | Status |'
        echo '| --- | --- | --- |'
        sort -t'|' -k1,1nr "$results" | head -n 5 | awk -F'|' '{print "| " $2 " | " $1 "s | " $3 " |"}'
    } >> "$GITHUB_STEP_SUMMARY"
}

finish() {
    local pid tool worktree
    for pid in "${check_pid[@]}"; do kill_tree "$pid"; done
    wait 2> /dev/null || true
    for tool in $(awk -F'|' '$3 == "failed" {print $2}' "$results"); do
        echo "::group::$tool log"
        cat -- "$work/$tool.log" 2> /dev/null || true
        echo '::endgroup::'
    done
    for tool in $(awk -F'|' '$3 == "rate-limited" {print $2}' "$results"); do
        echo "::warning::Rate limited, skipped: $tool"
    done
    write_summary
    for worktree in "$work"/wt-*; do
        [[ -d $worktree ]] && git worktree remove --force "$worktree" 2> /dev/null || true
    done
    git worktree prune
    rm -rf -- "$work"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Discover TOOL in a new worktree of the start commit and commit an update there. Writes
# STATUS|VERSION|SECONDS|COMMIT to $work/TOOL.result.
run_check() {
    local tool=$1 worktree="$work/wt-$1" version status=0 start=$SECONDS elapsed
    exec > "$work/$tool.result" 2>> "$work/$tool.log"
    if ! git worktree add -q --detach "$worktree" "$base"; then
        echo 'failed||0|'
        return
    fi
    version=$("$worktree/lib/discover-tool.sh" --into-checkout "$tool") || status=$?
    elapsed=$(( SECONDS - start ))
    # Any version scheme (two to five dotted numbers); discover-tool.sh checks the tool's own scheme.
    if (( status )) || [[ ! $version =~ ^[0-9]+(\.[0-9]+){1,4}$ ]]; then
        (( status )) || printf 'Invalid version: %s\n' "$version" >&2
        if (( status == 75 )); then echo "rate-limited||$elapsed|"; else echo "failed||$elapsed|"; fi
        return
    fi
    git -C "$worktree" add -- metadata
    if git -C "$worktree" diff --cached --quiet; then
        echo "unchanged|$version|$elapsed|"
    elif git -C "$worktree" commit -q -m "Update: $tool $version" >&2; then
        echo "updated|$version|$elapsed|$(git -C "$worktree" rev-parse HEAD)"
    else
        echo "failed|$version|$elapsed|"
    fi
}

# Wait for one check, apply and push its update, and print its line.
collect() {
    local pid tool status version elapsed commit
    wait -n -p pid "${check_pid[@]}" || true
    [[ ${pid:-} ]] || return 0
    for tool in "${!check_pid[@]}"; do [[ ${check_pid[$tool]} == "$pid" ]] && break; done
    unset 'check_pid[$tool]'
    IFS='|' read -r status version elapsed commit < "$work/$tool.result" || status=failed
    if [[ $status == updated ]]; then
        if ! git cherry-pick "$commit" >> "$work/$tool.log" 2>&1; then
            git cherry-pick --abort 2> /dev/null || true
            status=failed
        elif ! git push -q origin HEAD:main >> "$work/$tool.log" 2>&1; then
            echo "::warning::Push failed after updating $tool; retrying with the next update"
        fi
    fi
    [[ $status != failed ]] || failed=1
    printf '%-20s %-14s %-12s %5ss\n' "$tool" "$version" "$status" "${elapsed:-0}"
    printf '%s|%s|%s|%s\n' "${elapsed:-0}" "$tool" "$status" "$version" >> "$results"
    git worktree remove --force "$work/wt-$tool" 2> /dev/null || true
}

# Random order, so rate limits do not always hit the same tools.
for tool in $(printf '%s\n' ${DISCOVER_TOOLS:-$(bin/toolshed discoverable)} | shuf); do
    while (( ${#check_pid[@]} >= jobs )); do collect; done
    run_check "$tool" &
    check_pid[$tool]=$!
done
while (( ${#check_pid[@]} )); do collect; done

if [[ $(git rev-parse HEAD) != "$base" ]]; then
    git push -q origin HEAD:main || failed=1
fi
exit "$failed"
