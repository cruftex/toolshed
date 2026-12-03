#!/usr/bin/env bash
set -euo pipefail

failed=0
git config user.name 'github-actions[bot]'
git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
# Random order, so rate limits do not always hit the same tools.
for tool in $(bin/toolshed discoverable | shuf); do
    echo "Discovering $tool"
    status=0
    version=$(lib/discover-tool.sh --into-checkout "$tool") || status=$?
    # Any version scheme (two to five dotted numbers); discover-tool.sh checks the tool's own scheme.
    if (( status )) || [[ ! $version =~ ^[0-9]+(\.[0-9]+){1,4}$ ]]; then
        git restore --staged --worktree -- metadata
        git clean -fd -- metadata
        if (( status == 75 )); then
            echo "Rate limited, skipped: $tool" >&2
        else
            echo "Discovery failed or returned an invalid version: $tool" >&2
            failed=1
        fi
        continue
    fi
    echo "Discovered $version"
    git add -- metadata
    if ! git diff --cached --quiet; then
        git commit -m "Update: $tool $version"
    fi
done

git push origin HEAD:main
exit "$failed"
