#!/usr/bin/env bash
_oracle_java25_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# The version recorded as installed, else (installed before recording) the newest version directory.
_oracle_java25_home=$(source "$_oracle_java25_root/lib/env.sh"
    version=$(head -n 1 -- "$TOOLSHED_STATE_DIR/installed/oracle-java25" 2> /dev/null) ||
        version=$(cd -- "$TOOLSHED_OPT_DIR/oracle-java25" 2> /dev/null && printf '%s\n' * | sort -V | tail -n 1)
    printf '%s/oracle-java25/%s' "$TOOLSHED_OPT_DIR" "$version")
if [[ -x "$_oracle_java25_home/bin/java" ]]; then
    export JAVA_HOME="$_oracle_java25_home"
    export PATH="$JAVA_HOME/bin:$PATH"
fi
unset _oracle_java25_root _oracle_java25_home
