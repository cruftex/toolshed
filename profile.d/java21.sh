#!/usr/bin/env bash
_java21_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# The version recorded as installed, else (installed before recording) the newest version directory.
_java21_home=$(source "$_java21_root/lib/env.sh"
    version=$(head -n 1 -- "$TOOLSHED_STATE_DIR/installed/java21" 2> /dev/null) ||
        version=$(cd -- "$TOOLSHED_OPT_DIR/java21" 2> /dev/null && printf '%s\n' * | sort -V | tail -n 1)
    printf '%s/java21/%s' "$TOOLSHED_OPT_DIR" "$version")
if [[ -x "$_java21_home/bin/java" ]]; then
    export JAVA_HOME="$_java21_home"
    export PATH="$JAVA_HOME/bin:$PATH"
fi
unset _java21_root _java21_home
