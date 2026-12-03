#!/usr/bin/env bash
# Unit tests for JSON settings (lib/install.sh): json_string and set_json_env, which installs use without jq.
set -euo pipefail
source <(knockout.sh fn-suite)
source "$TESTSUITE_DIR/../../lib/install.sh"
source "$TESTSUITE_DIR/lib/helpers.sh"

# A temporary directory with spaces in $case_dir, removed when the test exits, and a `jq` shim in $case_dir/shim
# that records each call in $case_dir/jq-called and fails.
setup_case() {
    case_dir=$(mktemp -d "${TMPDIR:-/tmp}/toolshed json test.XXXXXXXX")
    trap 'rm -rf -- "$case_dir"; _installer_cleanup' EXIT
    mkdir -p -- "$case_dir/shim"
    printf '#!/bin/sh\ntouch "%s/jq-called"\nexit 99\n' "$case_dir" > "$case_dir/shim/jq"
    chmod +x -- "$case_dir/shim/jq"
}

t_json_string_escapes_and_rejects_control_characters() {
    echo "# quotes and backslashes are escaped; control characters are refused"
    assert_eq "$(json_string 'DISABLE_UPDATES')" '"DISABLE_UPDATES"' plain
    assert_eq "$(json_string 'a"b\c')" '"a\"b\\c"' escaped
    assert_eq "$(json_string '')" '""' empty
    ! json_string $'a\nb' > /dev/null || fail 'newline accepted'
    ! json_string $'a\tb' > /dev/null || fail 'tab accepted'
}

t_new_settings_file_is_written_without_jq() {
    echo "# a missing settings file is created as valid JSON, mode 600, without calling jq"
    setup_case
    local settings="$case_dir/claude dir/settings.json"
    PATH="$case_dir/shim:$PATH" set_json_env "$settings" DISABLE_UPDATES 1
    [[ ! -e $case_dir/jq-called ]] || fail 'jq was called'
    assert_eq "$(jq -c . "$settings")" '{"env":{"DISABLE_UPDATES":"1"}}' content
    assert_eq "$(stat -c %a "$settings")" 600 mode
}

t_escaped_values_stay_valid_json() {
    echo "# keys and values with quotes and backslashes round-trip through JSON"
    setup_case
    set_json_env "$case_dir/settings.json" 'K"1' 'C:\dir "x"'
    assert_eq "$(jq -r '.env["K\"1"]' "$case_dir/settings.json")" 'C:\dir "x"' value
}

t_existing_settings_are_preserved() {
    echo "# an existing file keeps its other settings and its mode"
    setup_case
    printf '{"model":"opus","env":{"OTHER":"x"}}\n' > "$case_dir/settings.json"
    chmod 640 -- "$case_dir/settings.json"
    set_json_env "$case_dir/settings.json" DISABLE_UPDATES 1
    assert_eq "$(jq -c . "$case_dir/settings.json")" '{"model":"opus","env":{"OTHER":"x","DISABLE_UPDATES":"1"}}' content
    assert_eq "$(stat -c %a "$case_dir/settings.json")" 640 mode
}

testsuite_main "$@"
