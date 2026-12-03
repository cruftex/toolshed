#!/usr/bin/env bash
# Source this file to put Node.js 24 (node, npm, npx) first on PATH in the current shell.
_node24_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# The version recorded as installed, else (installed before recording) the newest version directory.
_node24_home=$(source "$_node24_root/lib/env.sh"
    version=$(head -n 1 -- "$TOOLSHED_STATE_DIR/installed/node24" 2> /dev/null) ||
        version=$(cd -- "$TOOLSHED_OPT_DIR/node24" 2> /dev/null && printf '%s\n' * | sort -V | tail -n 1)
    printf '%s/node24/%s' "$TOOLSHED_OPT_DIR" "$version")
if [[ -x "$_node24_home/bin/node" ]]; then
    export PATH="$_node24_home/bin:$PATH"
fi
unset _node24_root _node24_home
