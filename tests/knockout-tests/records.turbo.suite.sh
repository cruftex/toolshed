#!/usr/bin/env bash
# Unit tests for lib/records.sh: locating, checking and recording discovered artifacts.
set -euo pipefail
source <(knockout.sh fn-suite)
source "$TESTSUITE_DIR/../../lib/install.sh"
source "$TESTSUITE_DIR/../../lib/tool.sh"
source "$TESTSUITE_DIR/../../lib/records.sh"
source "$TESTSUITE_DIR/lib/helpers.sh"

t_descriptor_value_unquotes_and_defaults() {
    echo "# descriptor_value reads single-word settings without sourcing"
    setup_repo
    assert_eq "$(descriptor_value "$repo/tools/multi.sh" components '')" host=multi-host components
    assert_eq "$(descriptor_value "$repo/tools/demo.sh" table demo)" demo default
}

t_location_of_tool_platform() {
    echo "# a tool's platform key maps to its own table and archive kind"
    setup_repo
    record_location demo 1.2.10/linux-x64
    assert_eq "$record_table" "$repo/metadata/artifacts/demo.psv" table
    assert_eq "$record_version" 1.2.10 version
    assert_eq "$record_artifact" /linux-x64/archive/tar.gz artifact
}

t_location_of_component_alias() {
    echo "# a component alias maps to its owner's table, archive kind and component prefix"
    setup_repo
    record_location multi-host 2.0.0/linux_amd64
    assert_eq "$record_table" "$repo/metadata/artifacts/multitable.psv" table
    assert_eq "$record_artifact" host/linux-x64/archive/zip artifact
    record_location multi-host 2.0.0/darwin_arm64
    assert_eq "$record_artifact" host/darwin-aarch64/archive/zip artifact
}

t_location_of_license() {
    echo "# license keys record <component>/license"
    setup_repo
    record_location demo 1.2.10/license
    assert_eq "$record_artifact" /license tool
    record_location multi-host 2.0.0/license
    assert_eq "$record_artifact" host/license component
}

t_location_rejects_unknown_tool_and_bad_key() {
    echo "# unknown tools and malformed keys fail"
    setup_repo
    ! (record_location nope 1.0.0/linux-x64) 2>/dev/null || fail 'unknown tool accepted'
    ! (record_location demo 1.0.0/linux-x64/x) 2>/dev/null || fail 'malformed key accepted'
}

t_check_accepts_matching_and_new_checksums() {
    echo "# matching or unrecorded checksums pass the check"
    setup_repo
    check_recorded_checksums demo 1.2.10/linux-x64 2222222222222222222222222222222222222222222222222222222222222222
    check_recorded_checksums demo 9.9.9/linux-x64 4444444444444444444444444444444444444444444444444444444444444444
    check_recorded_checksums multi-host 2.0.0/linux-x64 4444444444444444444444444444444444444444444444444444444444444444
}

t_check_rejects_conflicts_and_duplicates() {
    echo "# a different recorded checksum, or ambiguous records, fail"
    setup_repo
    local error
    error=$( (check_recorded_checksums demo 1.2.10/linux-x64 5555555555555555555555555555555555555555555555555555555555555555) 2>&1) &&
        fail 'conflict accepted'
    [[ $error == *'Conflicting archive metadata: demo 1.2.10/linux-x64'* ]] || fail "unexpected error: $error"
    sed -n 3p "$repo/metadata/artifacts/demo.psv" >> "$repo/metadata/artifacts/demo.psv"
    error=$( (check_recorded_checksums demo 1.2.10/linux-x64 2222222222222222222222222222222222222222222222222222222222222222) 2>&1) &&
        fail 'duplicate accepted'
    [[ $error == *'Duplicate artifact metadata'* ]] || fail "unexpected error: $error"
}

t_timestamp_is_read_or_missing_fails() {
    echo "# the recorded discovery time is authoritative; missing ones fail"
    setup_repo
    assert_eq "$(recorded_timestamp demo 1.2.9/linux-x64)" 2026-11-01T00:00:00Z timestamp
    ! (recorded_timestamp demo 1.3.0/linux-x64) 2>/dev/null || fail 'empty timestamp accepted'
    ! (recorded_timestamp demo 7.0.0/linux-x64) 2>/dev/null || fail 'missing record accepted'
}

t_record_round_trip() {
    echo "# record_checksums writes through artifact_metadata.py and keeps the first discovery time"
    setup_repo
    record_checksums multi-host 2.0.0/linux-x64 6666666666666666666666666666666666666666666666666666666666666666
    _discovery_timestamp=2027-01-01T00:00:00Z
    record_checksums multi-host 2.0.0/linux-x64 6666666666666666666666666666666666666666666666666666666666666666
    assert_eq "$(< "$repo/metadata/artifacts/multitable.psv")" \
        "version|artifact|sha256|discovered_at
2.0.0|host/linux-x64/archive/zip|6666666666666666666666666666666666666666666666666666666666666666|2026-11-19T10:00:00Z" table
    assert_eq "$(recorded_timestamp multi-host 2.0.0/linux-x64)" 2026-11-19T10:00:00Z timestamp
    ! (record_checksums multi-host 2.0.0/linux-x64 7777777777777777777777777777777777777777777777777777777777777777) 2>/dev/null ||
        fail 'conflicting record accepted'
}

t_empty_digest_is_filled_once() {
    echo "# an empty recorded digest is not yet known: it is filled once, keeping the discovery time"
    setup_repo
    printf '2.0.0|/linux-x64/archive/tar.gz||2026-01-01T00:00:00Z\n' >> "$repo/metadata/artifacts/demo.psv"
    check_recorded_checksums demo 2.0.0/linux-x64 8888888888888888888888888888888888888888888888888888888888888888
    record_checksums demo 2.0.0/linux-x64 8888888888888888888888888888888888888888888888888888888888888888
    grep -qxF '2.0.0|/linux-x64/archive/tar.gz|8888888888888888888888888888888888888888888888888888888888888888|2026-01-01T00:00:00Z' \
        "$repo/metadata/artifacts/demo.psv" || fail 'digest not filled'
    ! (check_recorded_checksums demo 2.0.0/linux-x64 9999999999999999999999999999999999999999999999999999999999999999) 2>/dev/null ||
        fail 'filled digest replaced'
}

t_url_is_recorded_once_and_read_back() {
    echo "# a recorded URL adds the url column, is read back by artifact_url and never changes"
    setup_repo
    local url='https://example.com/demo-2.0.0%2B1.tar.gz' error
    record_checksums demo 2.0.0/linux-x64 8888888888888888888888888888888888888888888888888888888888888888 "$url"
    assert_eq "$(head -n 1 "$repo/metadata/artifacts/demo.psv")" 'version|artifact|sha256|discovered_at|url' header
    assert_eq "$(artifact_url demo 2.0.0 /linux-x64/archive/tar.gz)" "$url" url
    assert_eq "$(artifact_url demo 1.2.9 /linux-x64/archive/tar.gz)" '' 'row without URL'
    assert_eq "$(artifact_url demo 7.0.0 /linux-x64/archive/tar.gz)" '' 'missing row'
    assert_eq "$(artifact_url nope 1.0.0 /linux-x64/archive/tar.gz)" '' 'missing table'
    record_location demo 2.0.0/linux-x64
    assert_eq "$(recorded_field 5)" "$url" 'recorded field'
    check_recorded_checksums demo 2.0.0/linux-x64 8888888888888888888888888888888888888888888888888888888888888888 "$url"
    check_recorded_checksums demo 2.0.0/linux-x64 8888888888888888888888888888888888888888888888888888888888888888
    error=$( (check_recorded_checksums demo 2.0.0/linux-x64 8888888888888888888888888888888888888888888888888888888888888888 \
        https://example.com/other.tar.gz) 2>&1) && fail 'conflicting URL accepted'
    [[ $error == *'Conflicting archive URL: demo 2.0.0/linux-x64'* ]] || fail "unexpected error: $error"
    record_checksums demo 1.2.9/linux-x64 1111111111111111111111111111111111111111111111111111111111111111 https://example.com/old.tar.gz
    assert_eq "$(artifact_url demo 1.2.9 /linux-x64/archive/tar.gz)" https://example.com/old.tar.gz 'filled URL'
}

t_artifact_url_rejects_ambiguous_or_invalid_rows() {
    echo "# duplicate rows and malformed URLs are not used"
    setup_repo
    printf 'version|artifact|sha256|discovered_at|url\n2.0.0|/linux-x64/archive/tar.gz|%s||http://example.com/x\n' \
        "$(printf '8%.0s' {1..64})" > "$repo/metadata/artifacts/demo.psv"
    ! artifact_url demo 2.0.0 /linux-x64/archive/tar.gz 2>/dev/null || fail 'http URL accepted'
    printf '2.0.0|/linux-x64/archive/tar.gz|||https://example.com/x\n' >> "$repo/metadata/artifacts/demo.psv"
    ! artifact_url demo 2.0.0 /linux-x64/archive/tar.gz 2>/dev/null || fail 'duplicate rows accepted'
}

# setup_repo plus a local metadata directory (TOOLSHED_METADATA_DIR) outside the checkout, holding demo rows in
# OVERLAY_ROWS (without header).
setup_overlay() {
    setup_repo
    TOOLSHED_METADATA_DIR="$case_dir/local metadata"
    mkdir -p -- "$TOOLSHED_METADATA_DIR/artifacts"
    printf 'version|artifact|sha256|discovered_at|url\n%s' "${1:-}" > "$TOOLSHED_METADATA_DIR/artifacts/demo.psv"
}

t_rows_merge_checkout_and_local_metadata() {
    echo "# local rows are added; a key in both is one row with the checkout's values, empty ones filled"
    setup_overlay "1.2.10|/linux-x64/archive/tar.gz|2222222222222222222222222222222222222222222222222222222222222222|2026-11-30T00:00:00Z|https://example.com/b.tar.gz
1.3.0|/linux-x64/archive/tar.gz|3333333333333333333333333333333333333333333333333333333333333333|2026-11-20T00:00:00Z|
1.4.0|/linux-x64/archive/tar.gz|4444444444444444444444444444444444444444444444444444444444444444|2026-11-25T00:00:00Z|
"
    assert_eq "$(artifact_rows demo)" \
        "1.2.9|/linux-x64/archive/tar.gz|1111111111111111111111111111111111111111111111111111111111111111|2026-11-01T00:00:00Z|
1.2.10|/linux-x64/archive/tar.gz|2222222222222222222222222222222222222222222222222222222222222222|2026-11-18T00:00:00Z|https://example.com/b.tar.gz
1.3.0|/linux-x64/archive/tar.gz|3333333333333333333333333333333333333333333333333333333333333333|2026-11-20T00:00:00Z|
1.4.0|/linux-x64/archive/tar.gz|4444444444444444444444444444444444444444444444444444444444444444|2026-11-25T00:00:00Z|" rows
    assert_eq "$(artifact_checksum demo 1.4.0 /linux-x64/archive/tar.gz)" \
        4444444444444444444444444444444444444444444444444444444444444444 'local checksum'
    assert_eq "$(artifact_url demo 1.2.10 /linux-x64/archive/tar.gz)" https://example.com/b.tar.gz 'local URL'
    tool_settings demo
    assert_eq "$(complete_versions linux-x64 | sort -V)" "1.2.9 2026-11-01T00:00:00Z
1.2.10 2026-11-18T00:00:00Z
1.3.0 2026-11-20T00:00:00Z
1.4.0 2026-11-25T00:00:00Z" 'complete versions'
}

t_rows_reject_conflicting_local_metadata() {
    echo "# a different digest in the local metadata makes the table unusable"
    setup_overlay "1.2.10|/linux-x64/archive/tar.gz|5555555555555555555555555555555555555555555555555555555555555555|2026-11-30T00:00:00Z|
"
    local error
    error=$(artifact_rows demo 2>&1 >/dev/null) && fail 'conflict accepted'
    [[ $error == *'Conflicting artifact metadata: 1.2.10 /linux-x64/archive/tar.gz'* ]] || fail "unexpected error: $error"
    ! artifact_checksum demo 1.2.9 /linux-x64/archive/tar.gz 2>/dev/null || fail 'checksum selected from a conflicting table'
    error=$( (check_recorded_checksums demo 1.4.0/linux-x64 4444444444444444444444444444444444444444444444444444444444444444) 2>&1) &&
        fail 'discovery accepted a conflicting table'
    [[ $error == *'Conflicting artifact metadata in the checkout and'* ]] || fail "unexpected error: $error"
}

t_same_directory_is_read_once() {
    echo "# TOOLSHED_METADATA_DIR naming the checkout's metadata (--into-checkout) reads and writes the checkout"
    setup_repo
    TOOLSHED_METADATA_DIR="$repo/metadata/../metadata"
    assert_eq "$(metadata_dirs)" "$repo/metadata" dirs
    record_checksums demo 2.0.0/linux-x64 8888888888888888888888888888888888888888888888888888888888888888
    grep -q '^2\.0\.0|' "$repo/metadata/artifacts/demo.psv" || fail 'not recorded into the checkout'
}

t_discovery_records_locally_and_keeps_the_checkout() {
    echo "# discovery writes only the local metadata; releases the checkout already holds write nothing"
    setup_overlay
    rm -- "$TOOLSHED_METADATA_DIR/artifacts/demo.psv"
    local before
    before=$(cksum < "$repo/metadata/artifacts/demo.psv")
    record_checksums demo 1.2.10/linux-x64 2222222222222222222222222222222222222222222222222222222222222222
    [[ ! -e $TOOLSHED_METADATA_DIR/artifacts/demo.psv ]] || fail 'known release recorded again'
    record_checksums demo 2.0.0/linux-x64 8888888888888888888888888888888888888888888888888888888888888888
    record_checksums demo 1.3.0/linux-x64 3333333333333333333333333333333333333333333333333333333333333333
    assert_eq "$(cksum < "$repo/metadata/artifacts/demo.psv")" "$before" 'checkout table'
    assert_eq "$(< "$TOOLSHED_METADATA_DIR/artifacts/demo.psv")" "version|artifact|sha256|discovered_at
1.3.0|/linux-x64/archive/tar.gz|3333333333333333333333333333333333333333333333333333333333333333|2026-11-19T10:00:00Z
2.0.0|/linux-x64/archive/tar.gz|8888888888888888888888888888888888888888888888888888888888888888|2026-11-19T10:00:00Z" 'local table'
    assert_eq "$(recorded_timestamp demo 1.3.0/linux-x64)" 2026-11-19T10:00:00Z 'filled timestamp'
    assert_eq "$(recorded_timestamp demo 1.2.10/linux-x64)" 2026-11-18T00:00:00Z 'checkout timestamp'
}

testsuite_main "$@"
