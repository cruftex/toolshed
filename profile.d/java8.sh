#!/usr/bin/env bash
_java8_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# The version recorded as installed, else (installed before recording) the newest version directory.
_java8_home=$(source "$_java8_root/lib/env.sh"
    version=$(head -n 1 -- "$TOOLSHED_STATE_DIR/installed/java8" 2> /dev/null) ||
        version=$(cd -- "$TOOLSHED_OPT_DIR/java8" 2> /dev/null && printf '%s\n' * | sort -V | tail -n 1)
    printf '%s/java8/%s' "$TOOLSHED_OPT_DIR" "$version")
if [[ -x "$_java8_home/bin/java" ]]; then
    export JAVA_HOME="$_java8_home"
    export PATH="$JAVA_HOME/bin:$PATH"
fi
unset _java8_root _java8_home
