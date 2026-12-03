#!/usr/bin/env bash
_java25_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# The version recorded as installed, else (installed before recording) the newest version directory.
_java25_home=$(source "$_java25_root/lib/env.sh"
    version=$(head -n 1 -- "$TOOLSHED_STATE_DIR/installed/java25" 2> /dev/null) ||
        version=$(cd -- "$TOOLSHED_OPT_DIR/java25" 2> /dev/null && printf '%s\n' * | sort -V | tail -n 1)
    printf '%s/java25/%s' "$TOOLSHED_OPT_DIR" "$version")
if [[ -x "$_java25_home/bin/java" ]]; then
    export JAVA_HOME="$_java25_home"
    export PATH="$JAVA_HOME/bin:$PATH"
fi
unset _java25_root _java25_home
