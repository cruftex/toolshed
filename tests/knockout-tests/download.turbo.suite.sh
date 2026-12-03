#!/usr/bin/env bash
# Unit tests for _installer_download (lib/install.sh): the GitHub token, HTTP 403 hints and HTTP 429 skips.
set -euo pipefail
source <(knockout.sh fn-suite)
source "$TESTSUITE_DIR/../../lib/install.sh"
source "$TESTSUITE_DIR/lib/helpers.sh"

# A curl stand-in: records its arguments and stdin, then answers with HTTP status $http_status (200 writes the output).
curl() {
    local out='' previous=''
    printf '%s\n' "$@" > "$case_dir/argv"
    cat > "$case_dir/stdin"
    for argument in "$@"; do [[ $previous != --output ]] || out=$argument; previous=$argument; done
    if [[ $http_status == 200 ]]; then printf 'body' > "$out"; return 0; fi
    printf 'curl: (22) The requested URL returned error: %s\n' "$http_status" >&2
    return 22
}

setup_download() {
    case_dir=$(mktemp -d "${TMPDIR:-/tmp}/toolshed download.XXXXXXXX")
    trap 'rm -rf -- "$case_dir"' EXIT
    unset TOOLSHED_GITHUB_TOKEN _toolshed_capture_peer
}

t_github_token_only_for_the_github_api_and_only_on_stdin() {
    echo "# the token goes to api.github.com only, as a curl config on stdin, never as an argument"
    setup_download
    http_status=200
    TOOLSHED_GITHUB_TOKEN=ghs_secret _installer_download https://api.github.com/repos/a/b/releases/latest "$case_dir/out"
    grep -qx -- '--config' "$case_dir/argv" || fail 'no --config -'
    ! grep -q ghs_secret "$case_dir/argv" || fail 'token in argv'
    assert_eq "$(< "$case_dir/stdin")" 'header = "Authorization: Bearer ghs_secret"' header
    TOOLSHED_GITHUB_TOKEN=ghs_secret _installer_download https://example.com/file "$case_dir/out"
    ! grep -q -- '--config' "$case_dir/argv" || fail 'config for another host'
    ! grep -q ghs_secret "$case_dir/stdin" || fail 'token sent to another host'
    _installer_download https://api.github.com/x "$case_dir/out"
    ! grep -q -- '--config' "$case_dir/argv" || fail 'config without a token'
    assert_eq "$(< "$case_dir/out")" body output
    [[ ! -e $case_dir/out.errors ]] || fail 'errors file left'
}

t_github_403_hints_at_the_token() {
    echo "# a 403 from the GitHub API fails with a hint to set (or check) TOOLSHED_GITHUB_TOKEN; other hosts get none"
    setup_download
    http_status=403
    ! _installer_download https://api.github.com/x "$case_dir/out" 2> "$case_dir/errors" || fail 'succeeded'
    grep -q 'set TOOLSHED_GITHUB_TOKEN' "$case_dir/errors" || fail "$(< "$case_dir/errors")"
    grep -q 'returned error: 403' "$case_dir/errors" || fail 'curl message lost'
    ! TOOLSHED_GITHUB_TOKEN=t _installer_download https://api.github.com/x "$case_dir/out" 2> "$case_dir/errors" || fail 'succeeded'
    grep -q 'check TOOLSHED_GITHUB_TOKEN' "$case_dir/errors" || fail "$(< "$case_dir/errors")"
    ! _installer_download https://example.com/x "$case_dir/out" 2> "$case_dir/errors" || fail 'succeeded'
    ! grep -q TOOLSHED_GITHUB_TOKEN "$case_dir/errors" || fail 'hint for another host'
}

t_rate_limit_exits_75_with_a_warning() {
    echo "# a 429 is not retried: a warning naming the host, exit status 75"
    setup_download
    http_status=429
    local status=0
    (_installer_download https://repo.maven.apache.org/maven2/x "$case_dir/out") 2> "$case_dir/errors" || status=$?
    assert_eq "$status" 75 status
    grep -q 'WARNING: repo.maven.apache.org is rate limiting (HTTP 429)' "$case_dir/errors" || fail "$(< "$case_dir/errors")"
    assert_eq "$(grep -c -- '^--retry' "$case_dir/argv" || true)" 0 'no retry'
}

t_invalid_token_is_rejected() {
    echo "# a token that would break the curl config is rejected"
    setup_download
    http_status=200
    local status=0
    (TOOLSHED_GITHUB_TOKEN='a" b' _installer_download https://api.github.com/x "$case_dir/out") 2> /dev/null || status=$?
    assert_eq "$status" 1 status
}

testsuite_main "$@"
