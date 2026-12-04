#!/usr/bin/env bash
# Unit tests for _installer_download and download_verified (lib/install.sh): the GitHub token, HTTP 403 hints, HTTP 429
# skips and the peer and header capture of discovery.
set -euo pipefail
source <(knockout.sh fn-suite)
source "$TESTSUITE_DIR/../../lib/install.sh"
source "$TESTSUITE_DIR/lib/helpers.sh"

# A curl stand-in: records its arguments and stdin, then answers with HTTP status $http_status (200 writes the output).
curl() {
    local out='' previous=''
    printf '%s\n' "$@" > "$case_dir/argv"
    cat > "$case_dir/stdin"
    for argument in "$@"; do
        [[ $previous != --output ]] || out=$argument
        # Discovery's write-out: the peer lines on stdout, the headers JSON into the %output{FILE}.
        if [[ $previous == --write-out && $argument =~ %output\{([^}]*)\} ]]; then
            printf '192.0.2.7\nhttps://cdn.example.test/final\n'
            printf '{"last-modified":["Sun, 27 Sep 2026 20:41:32 GMT"],"set-cookie":["a=b"]}' > "${BASH_REMATCH[1]}"
        fi
        previous=$argument
    done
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

t_discovery_captures_peer_and_headers() {
    echo "# with _toolshed_capture_peer=1, OUTPUT.peer gets the peer lines and OUTPUT.headers the response headers"
    setup_download
    http_status=200 _toolshed_capture_peer=1
    _installer_download https://example.com/file "$case_dir/out"
    assert_eq "$(head -n 2 "$case_dir/out.peer" | paste -sd' ')" '192.0.2.7 https://cdn.example.test/final' peer
    assert_eq "$(jq -r '.["last-modified"][0]' "$case_dir/out.headers")" 'Sun, 27 Sep 2026 20:41:32 GMT' headers
    http_status=500
    ! _installer_download https://example.com/file "$case_dir/failed" 2> /dev/null || fail 'succeeded'
    [[ ! -e $case_dir/failed.headers && ! -e $case_dir/failed.peer ]] || fail 'capture left after a failure'
}

t_download_verified_moves_the_capture_of_a_download_only() {
    echo "# download_verified hands a fresh download's capture to CAPTURE, keeps none in the cache, and has none when cached"
    setup_download
    local digest
    http_status=200 _toolshed_capture_peer=1
    digest=$(printf 'body' | sha256sum)
    download_verified https://example.com/file "${digest%% *}" "$case_dir/cache dir/file" "$case_dir/capture"
    [[ -f $case_dir/capture.peer && -f $case_dir/capture.headers ]] || fail 'capture not moved'
    assert_eq "$(find "$case_dir/cache dir" -type f | wc -l)" 1 'cache files'
    download_verified https://example.com/file "${digest%% *}" "$case_dir/cache dir/file" "$case_dir/cached"
    [[ ! -e $case_dir/cached.peer && ! -e $case_dir/cached.headers ]] || fail 'capture for a cached file'
}

testsuite_main "$@"
