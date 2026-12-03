#!/usr/bin/env bash
# Discovery records in <metadata>/artifacts/<table>.psv, where <metadata> is `record_metadata_dir` (TOOLSHED_METADATA_DIR,
# else the checkout's). Checks read the merged view of the checkout and that directory (`artifact_rows`).
# Functions only; source after lib/tool.sh. Reads use awk; validating and writing the PSV stays in
# lib/artifact_metadata.py.

# Set record_table (the file to write), record_table_name, record_version and record_artifact for NAME (a tool or
# component alias such as codex-code-mode-host) and KEY (VERSION/PLATFORM or VERSION/license).
record_location() {
    local name=$1 platform=${2#*/} owner=$1 component='' found file archive
    local -A settings=()
    [[ $2 == */* && $platform != */* ]] || _installer_fail "Invalid discovery key: $2"
    record_version=${2%%/*}
    # One pass over all descriptors: the first `components=` pair COMPONENT=ALIAS naming NAME gives its owner.
    found=$(awk -v name="$name" '/^components=/ {
            value = substr($0, 12); gsub(/[\047"]/, "", value)
            n = split(value, pairs, " ")
            for (i = 1; i <= n; i++) if (substr(pairs[i], index(pairs[i], "=") + 1) == name) {
                file = FILENAME; sub(/.*\//, "", file); sub(/\.sh$/, "", file)
                print file, substr(pairs[i], 1, index(pairs[i], "=") - 1); exit
            } }' "$toolshed_root"/tools/*.sh)
    [[ -z $found ]] || read -r owner component <<< "$found"
    file="$toolshed_root/tools/$owner.sh"
    [[ -f $file ]] || _installer_fail "Unknown tool: $owner"
    descriptor_read "$file" settings
    record_table_name=${settings[table]-$owner}
    record_table="$(record_metadata_dir)/artifacts/$record_table_name.psv"
    if [[ $platform == license ]]; then
        record_artifact="$component/license"
        return
    fi
    platform=${platform/linux_/linux-}
    platform=${platform/darwin_/darwin-}
    platform=${platform/amd64/x64}
    platform=${platform/arm64/aarch64}
    archive=${settings[archive]-tar.gz}
    [[ $archive == binary ]] || archive="archive/$archive"
    record_artifact="$component/$platform/$archive"
}

# Print FIELD (3 = sha256, 4 = discovered_at, 5 = url) of the located record, merged from the checkout and the local
# metadata. Status 1: no record, 2: duplicates, 3: the checkout and the local metadata disagree.
recorded_field() {
    local rows
    rows=$(artifact_rows "$record_table_name") || return 3
    awk -F'|' -v v="$record_version" -v a="$record_artifact" -v f="$1" \
        '$1 == v && $2 == a {print $f; n++} END {exit n > 1 ? 2 : !n}' <<< "$rows"
}

# Fail if NAME's KEY already has a different recorded SHA256, or a different recorded URL when URL is given
# (empty recorded values are not yet known).
check_recorded_checksums() {
    local recorded status=0
    record_location "$1" "$2"
    recorded=$(recorded_field 3) || status=$?
    (( status != 2 )) || _installer_fail "Duplicate artifact metadata: $1 $2"
    (( status != 3 )) || _installer_fail "Conflicting artifact metadata in the checkout and $TOOLSHED_METADATA_DIR: $1"
    (( status != 0 )) || [[ -z $recorded || $recorded == "$3" ]] || _installer_fail "Conflicting archive metadata: $1 $2"
    if [[ ${4:-} ]] && (( status == 0 )); then
        recorded=$(recorded_field 5)
        [[ -z $recorded || $recorded == "$4" ]] || _installer_fail "Conflicting archive URL: $1 $2"
    fi
}

# Record NAME's KEY with SHA256 and optionally its download URL, keeping an existing discovery time. Nothing is
# written when the merged records already hold it all (for example a release the checkout has since recorded).
record_checksums() {
    local timestamp url=''
    check_recorded_checksums "$1" "$2" "$3" "${4:-}"
    if [[ $(recorded_field 3) == "$3" ]] && timestamp=$(recorded_field 4) && [[ $timestamp ]] &&
            { [[ -z ${4:-} ]] || { url=$(recorded_field 5) && [[ $url == "$4" ]]; }; }; then
        return 0
    fi
    python3 "$_installer_library_dir/artifact_metadata.py" record \
        "$record_table" "$record_version" "$record_artifact" "$3" "$_discovery_timestamp" ${4:+"$4"}
}

# Print the authoritative discovery time of NAME's KEY.
recorded_timestamp() {
    local timestamp
    record_location "$1" "$2"
    timestamp=$(recorded_field 4) && [[ $timestamp ]] || _installer_fail "Missing discovery timestamp: $1 $2"
    printf '%s\n' "$timestamp"
}
