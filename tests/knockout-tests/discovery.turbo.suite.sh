#!/usr/bin/env bash
# Unit tests for release-line discovery: node_latest, maven_latest, the Composer descriptor and TOOL@VERSION (lib/update.sh).
set -euo pipefail
source <(knockout.sh fn-suite)
source "$TESTSUITE_DIR/../../lib/update.sh"
source "$TESTSUITE_DIR/lib/helpers.sh"
sources="$TESTSUITE_DIR/../.."
sum16=$(printf 'a%.0s' {1..64})
sum22=$(printf 'b%.0s' {1..64})
sum22old=$(printf 'c%.0s' {1..64})

# Serve the publisher files from $case_dir/web, keyed by URL without https://; anything else fails.
# With stub_capture=1, it also writes the peer and headers files discovery's downloads have.
_installer_download() {
    local file="$case_dir/web/${1#https://}"
    [[ -f $file ]] || { printf 'unexpected download: %s\n' "$1" >&2; return 1; }
    cp -- "$file" "$2"
    if [[ ${stub_capture:-} == 1 ]]; then
        printf '192.0.2.30\n%s\n' "$1" > "$2.peer"
        printf '{"last-modified":["Mon, 02 Nov 2026 10:00:00 GMT"],"x-request-id":["r"]}' > "$2.headers"
    fi
}

# Publish URL (without https://) with CONTENT.
publish() {
    mkdir -p -- "$case_dir/web/$(dirname -- "$1")"
    printf '%s' "$2" > "$case_dir/web/$1"
}

# setup_repo with the real descriptor of TOOL, loaded, and the discovery state discover_tool provides.
setup_discovery() {
    setup_repo
    cp -- "$sources/tools/$1.sh" "$repo/tools/"
    TOOLSHED_OPT_DIR="$case_dir/opt"
    load_tool "$1"
    declare -gA discovered=() discovered_url=() discovered_checksum_url=() discovered_checksum_peer=()
    stage_directory staging
    version='' checksum='' provenance_url='' provenance_peer=''
}

# A release index with 16.20.2, 22.23.4 and 22.23.5 and their checksum files.
publish_node() {
    publish nodejs.org/dist/index.json \
        '[{"version":"v24.1.0"},{"version":"v22.23.5"},{"version":"v22.23.4"},{"version":"v16.20.2"},{"version":"v22.9.0-rc.1"}]'
    publish nodejs.org/dist/v22.23.5/SHASUMS256.txt "$sum22  node-v22.23.5-linux-x64.tar.gz
$(printf 'd%.0s' {1..64})  node-v22.23.5-linux-arm64.tar.gz
"
    publish nodejs.org/dist/v22.23.4/SHASUMS256.txt "$sum22old  node-v22.23.4-linux-x64.tar.gz
$(printf 'e%.0s' {1..64})  node-v22.23.4-linux-arm64.tar.gz
"
    publish nodejs.org/dist/v16.20.2/SHASUMS256.txt "$sum16  node-v16.20.2-linux-x64.tar.gz
$(printf 'f%.0s' {1..64})  node-v16.20.2-linux-arm64.tar.gz
"
}

t_node_latest_picks_the_newest_of_its_line() {
    echo "# node_latest takes the newest release of its line and that archive's SHA-256 from SHASUMS256.txt"
    setup_discovery node22
    publish_node
    node_latest 22 "$staging"
    assert_eq "$version" 22.23.5 version
    assert_eq "${discovered[linux-x64]}" "$sum22" checksum
    assert_eq "$provenance_url" https://nodejs.org/dist/v22.23.5/SHASUMS256.txt provenance
}

t_node_latest_takes_a_requested_version() {
    echo "# a requested version (discover node22@22.23.4) is used when the index lists it"
    setup_discovery node22
    publish_node
    TOOLSHED_DISCOVER_VERSION=22.23.4 node_latest 22 "$staging"
    assert_eq "$version" 22.23.4 version
    assert_eq "${discovered[linux-x64]}" "$sum22old" checksum
    local error
    error=$( (TOOLSHED_DISCOVER_VERSION=22.23.3 node_latest 22 "$staging") 2>&1) && fail 'unlisted version accepted'
    [[ $error == *'Node.js 22.23.3 is not in the release index'* ]] || fail "unexpected error: $error"
    error=$( (TOOLSHED_DISCOVER_VERSION=16.20.2 node_latest 22 "$staging") 2>&1) && fail 'other line accepted'
    [[ $error == *'Invalid node22 version: 16.20.2'* ]] || fail "unexpected error: $error"
}

# Apache's Maven metadata listing 3.9.16, 3.10.0 and 3.10.2, and the 3.10.0 archive with its SHA-512.
publish_maven() {
    local base=repo.maven.apache.org/maven2/org/apache/maven/apache-maven sum
    publish $base/maven-metadata.xml '<metadata><versioning><versions><version>3.9.16</version><version>3.10.0</version><version>3.10.2</version></versions></versioning></metadata>'
    publish $base/3.10.0/apache-maven-3.10.0-bin.tar.gz 'maven 3.10.0'
    sum=$(printf 'maven 3.10.0' | sha512sum)
    publish $base/3.10.0/apache-maven-3.10.0-bin.tar.gz.sha512 "${sum%% *}"
}

t_maven_latest_takes_a_requested_version() {
    echo "# a requested version (discover maven310@3.10.0) is used when Apache's metadata lists it"
    setup_discovery maven310
    publish_maven
    TOOLSHED_DISCOVER_VERSION=3.10.0 maven_latest 3.10 "$staging"
    local expected error
    expected=$(printf 'maven 3.10.0' | sha256sum)
    assert_eq "$version" 3.10.0 version
    assert_eq "${discovered[linux-x64]}" "${expected%% *}" checksum
    error=$( (TOOLSHED_DISCOVER_VERSION=3.10.1 maven_latest 3.10 "$staging") 2>&1) && fail 'unlisted version accepted'
    [[ $error == *"Maven 3.10.1 is not in Apache's release metadata"* ]] || fail "unexpected error: $error"
    error=$( (TOOLSHED_DISCOVER_VERSION=3.9.16 maven_latest 3.10 "$staging") 2>&1) && fail 'other line accepted'
    [[ $error == *'Invalid maven310 version: 3.9.16'* ]] || fail "unexpected error: $error"
}

t_node_latest_does_not_go_back() {
    echo "# without a requested version, an index older than the recorded release is refused"
    setup_discovery node16
    publish_node
    printf 'version|artifact|sha256|discovered_at\n16.20.3|/linux-x64/archive/tar.gz|%s|\n' "$sum16" \
        > "$repo/metadata/artifacts/node16.psv"
    local error
    error=$( (node_latest 16 "$staging") 2>&1) && fail 'older release accepted'
    [[ $error == *'would go back from recorded Node.js 16.20.3'* ]] || fail "unexpected error: $error"
}

t_node_latest_requires_a_valid_checksum() {
    echo "# a missing or malformed SHASUMS256.txt line fails discovery"
    setup_discovery node16
    publish_node
    publish nodejs.org/dist/v16.20.2/SHASUMS256.txt "XYZ  node-v16.20.2-linux-x64.tar.gz
"
    ! (node_latest 16 "$staging") 2>/dev/null || fail 'malformed checksum accepted'
    publish nodejs.org/dist/v16.20.2/SHASUMS256.txt "$sum16  node-v16.20.2-linux-x64.tar.xz
"
    ! (node_latest 16 "$staging") 2>/dev/null || fail 'missing checksum accepted'
}

t_node_license_reads_the_host_archive() {
    echo "# node_license reads LICENSE under the host platform's archive root (linux-arm64 on aarch64)"
    setup_discovery node22
    local platform root
    for platform in linux-x64 linux-aarch64; do
        platform_string() { echo "$platform"; }
        root=node-v22.23.5-$( [[ $platform == linux-x64 ]] && echo linux-x64 || echo linux-arm64 )
        mkdir -p -- "$case_dir/$platform/$root"
        printf 'license %s\n' "$platform" > "$case_dir/$platform/$root/LICENSE"
        tar -czf "$case_dir/$platform.tar.gz" -C "$case_dir/$platform" "$root"
        node_license 22.23.5 "$case_dir/$platform.txt" "$case_dir/$platform.tar.gz"
        assert_eq "$(cat "$case_dir/$platform.txt")" "license $platform" "$platform license"
    done
}

t_requested_version_needs_support() {
    echo "# TOOL@VERSION discovery is refused for tools without discover_version=yes"
    setup_repo
    load_tool demo
    local error
    error=$( (TOOLSHED_DISCOVER_VERSION=1.2.9 requested_discovery_version) 2>&1) && fail 'accepted'
    [[ $error == *'demo discovery cannot select a version'* ]] || fail "unexpected error: $error"
    assert_eq "$(requested_discovery_version)" '' 'latest without a request'
}

# The Composer channel list, a phar and its .sha256sum; verify_gpg_signature is stubbed to record its arguments.
setup_composer() {
    setup_discovery composer
    publish getcomposer.org/versions \
        '{"2":[{"version":"2.11.3","lts":false},{"version":"2.2.33","lts":true}],"2.2":[{"version":"2.2.33","lts":true}]}'
    publish getcomposer.org/download/2.11.3/composer.phar $'#!/usr/bin/env php\n<?php const VERSION = \'2.11.3\';\n'
    publish getcomposer.org/download/2.11.3/composer.phar.asc signature
    publish "${tool[key_url]#https://}" key
    phar_sum=$(sha256sum < "$case_dir/web/getcomposer.org/download/2.11.3/composer.phar")
    phar_sum=${phar_sum%% *}
    publish getcomposer.org/download/2.11.3/composer.phar.sha256sum "$phar_sum  composer.phar"
    verify_gpg_signature() {
        printf '%s|%s\n' "${1##*/}" "$4" > "$case_dir/gpg"
    }
}

t_composer_latest_is_signed_and_matches_its_checksum() {
    echo "# Composer discovery takes the maintained 2.x release, checks the signature and the published SHA-256"
    setup_composer
    tool_latest "$staging"
    assert_eq "$version" 2.11.3 version
    assert_eq "${discovered[linux-x64]}" "$phar_sum" checksum
    assert_eq "$(< "$case_dir/gpg")" "composer.phar|161DFBE342889F01DDAC4E61CBB3D576F2A0946F" signature
    assert_eq "$provenance_url" https://getcomposer.org/download/2.11.3/composer.phar.sha256sum provenance
}

t_composer_rejects_a_mismatching_checksum_or_signature() {
    echo "# a published SHA-256 that differs from the signed phar, or a bad signature, fails discovery"
    setup_composer
    publish getcomposer.org/download/2.11.3/composer.phar.sha256sum "$(printf 'e%.0s' {1..64})  composer.phar"
    local error
    error=$( (tool_latest "$staging") 2>&1) && fail 'mismatch accepted'
    [[ $error == *'does not match its published SHA-256'* ]] || fail "unexpected error: $error"
    verify_gpg_signature() { _installer_fail 'bad signature'; }
    ! (tool_latest "$staging") 2>/dev/null || fail 'bad signature accepted'
}

t_composer_validation_without_php() {
    echo "# without PHP, validation checks the PHP entry point and the declared version"
    setup_composer
    local phar="$case_dir/web/getcomposer.org/download/2.11.3/composer.phar"
    command() { [[ $1 == -v && $2 == php ]] && return 1; builtin command "$@"; }
    tool_validate "$phar" 2.11.3 || fail 'valid phar rejected'
    ! tool_validate "$phar" 2.11.4 || fail 'other version accepted'
    printf '#!/bin/sh\nconst VERSION = %s;\n' "'2.11.3'" > "$case_dir/other"
    ! tool_validate "$case_dir/other" 2.11.3 || fail 'non-PHP entry point accepted'
}

# Publish Adoptium's answer for Temurin 21 with PATCH (0 for none) for each architecture: the package NAME (for x64; its
# aarch64 name replaces the architecture), the aarch64 checksum $sum16 and optionally another aarch64 BUILD.
publish_adoptium() {
    local patch=$1 short=$2 name=$3 arch build sum
    for arch in x64 aarch64; do
        build=7 sum=$sum22
        [[ $arch == x64 ]] || build=${4:-7} sum=$sum16 name=${name/_x64_/_aarch64_} name=${name/_7.tar/_$build.tar}
        publish "api.adoptium.net/v3/assets/latest/21/hotspot?architecture=$arch&image_type=jdk&os=linux&vendor=eclipse" "[
          {\"binary\": {\"image_type\": \"jdk\", \"os\": \"linux\", \"architecture\": \"$arch\", \"heap_size\": \"normal\",
            \"package\": {\"name\": \"$name\", \"checksum\": \"$sum\",
              \"link\": \"https://github.com/adoptium/temurin21-binaries/releases/download/jdk-$short%2B$build/$name\"}},
           \"release_name\": \"jdk-$short+$build\",
           \"version\": {\"major\": 21, \"minor\": 0, \"security\": 13, \"patch\": $patch, \"build\": $build,
             \"openjdk_version\": \"$short+$build-LTS\"}},
          {\"binary\": {\"image_type\": \"jre\", \"os\": \"linux\", \"architecture\": \"$arch\", \"heap_size\": \"normal\"}}]"
    done
}

t_adoptium_latest_reads_a_temurin_line() {
    echo "# adoptium_latest takes each platform's JEP 322 version, checksum and recorded URL; a mismatch fails"
    setup_discovery java21
    publish_adoptium 1 21.0.13.1 OpenJDK21U-jdk_x64_linux_hotspot_21.0.13.1_7.tar.gz
    adoptium_latest 21 "$staging"
    assert_eq "$version" 21.0.13.1 version
    assert_eq "${discovered[linux-x64]}" "$sum22" checksum
    assert_eq "${discovered_url[linux-x64]}" \
        https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B7/OpenJDK21U-jdk_x64_linux_hotspot_21.0.13.1_7.tar.gz url
    assert_eq "${discovered[linux-aarch64]}" "$sum16" 'aarch64 checksum'
    assert_eq "${discovered_url[linux-aarch64]}" \
        https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B7/OpenJDK21U-jdk_aarch64_linux_hotspot_21.0.13.1_7.tar.gz 'aarch64 url'
    assert_eq "${discovered_checksum_url[linux-aarch64]}" \
        'https://api.adoptium.net/v3/assets/latest/21/hotspot?architecture=aarch64&image_type=jdk&os=linux&vendor=eclipse' \
        'aarch64 checksum source'
    publish_adoptium 0 21.0.13 OpenJDK21U-jdk_x64_linux_hotspot_21.0.13_7.tar.gz
    adoptium_latest 21 "$staging"
    assert_eq "$version" 21.0.13 'no patch part'
    publish_adoptium 0 21.0.13 OpenJDK21U-jdk_x64_linux_hotspot_21.0.13_7.tar.gz 8
    local error
    error=$( (adoptium_latest 21 "$staging") 2>&1) && fail 'different builds accepted'
    [[ $error == *'releases differ between platforms'* ]] || fail "unexpected error: $error"
    publish_adoptium 0 21.0.13 OpenJDK25U-jdk_x64_linux_hotspot_21.0.13_7.tar.gz
    ! (adoptium_latest 21 "$staging") 2> /dev/null || fail 'wrong package accepted'
    ! (adoptium_latest 25 "$staging") 2> /dev/null || fail 'other feature accepted'
}

# A demo tool whose 1.2.9 and 1.2.10 archives are published, recorded with their real digests; 1.2.10 already has
# its archive download in the provenance.
setup_backfill() {
    setup_repo
    local version sum
    printf 'kind=bin\nurl=https://example.test/{version}/demo.tar.gz\n' > "$repo/tools/demo.sh"
    printf 'version|artifact|sha256|discovered_at\n' > "$repo/metadata/artifacts/demo.psv"
    for version in 1.2.9 1.2.10; do
        publish "example.test/$version/demo.tar.gz" "demo $version"
        sum=$(printf 'demo %s' "$version" | sha256sum)
        printf '%s|/linux-x64/archive/tar.gz|%s|2026-11-01T00:00:00Z\n' "$version" "${sum%% *}" >> "$repo/metadata/artifacts/demo.psv"
    done
    printf '{"1.2.10/linux-x64":{"archive":{"url":"https://example.test/1.2.10/demo.tar.gz"},"checksum_url":"https://example.test/sums","discovered_at":"2026-11-01T00:00:00Z","effective_url":null,"peer_ip":null}}' \
        > "$repo/metadata/provenance/demo.json"
    stub_capture=1 _toolshed_capture_peer=1 TOOLSHED_OPT_DIR="$case_dir/opt" TOOLSHED_DOWNLOAD_DIR="$case_dir/downloads"
}

t_backfill_records_missing_archive_downloads() {
    echo "# backfill_provenance downloads and verifies each release lacking an archive record and records only that"
    setup_backfill
    local output
    output=$(backfill_provenance demo)
    assert_eq "$output" $'demo 1.2.10/linux-x64: recorded\ndemo 1.2.9/linux-x64: Mon, 02 Nov 2026 10:00:00 GMT' output
    assert_eq "$(jq -c '.["1.2.9/linux-x64"] | [.archive.url, .archive.peer_ip, .archive.headers, .archive_observed_at, .checksum_url]' \
        "$repo/metadata/provenance/demo.json")" \
        '["https://example.test/1.2.9/demo.tar.gz","192.0.2.30",{"last-modified":["Mon, 02 Nov 2026 10:00:00 GMT"]},null,null]' new
    assert_eq "$(jq -c '.["1.2.10/linux-x64"].archive' "$repo/metadata/provenance/demo.json")" \
        '{"url":"https://example.test/1.2.10/demo.tar.gz"}' kept
    [[ ! -e $TOOLSHED_DOWNLOAD_DIR ]] || [[ -z $(find "$TOOLSHED_DOWNLOAD_DIR" -type f) ]] || fail 'download cached'
}

t_backfill_fills_an_existing_entry_and_latest_only() {
    echo "# an existing entry gets archive and archive_observed_at; with latest, only the newest release is fetched"
    setup_backfill
    printf '{"1.2.10/linux-x64":{"checksum_url":"https://example.test/sums","discovered_at":"2026-11-01T00:00:00Z","effective_url":null,"peer_ip":null},"1.2.9/linux-x64":{"checksum_url":"https://example.test/sums","discovered_at":"2026-11-01T00:00:00Z","effective_url":null,"peer_ip":null}}' \
        > "$repo/metadata/provenance/demo.json"
    assert_eq "$(backfill_provenance demo latest)" 'demo 1.2.10/linux-x64: Mon, 02 Nov 2026 10:00:00 GMT' output
    assert_eq "$(jq -c '[.[] | [.checksum_url, .archive_observed_at, (.archive.peer_ip // null)]]' "$repo/metadata/provenance/demo.json")" \
        '[["https://example.test/sums","2026-11-19T10:00:00Z","192.0.2.30"],["https://example.test/sums",null,null]]' entries
}

t_backfill_rejects_a_changed_archive() {
    echo "# an archive that no longer matches its recorded digest fails and records nothing"
    setup_backfill
    publish example.test/1.2.9/demo.tar.gz 'tampered'
    cp -- "$repo/metadata/provenance/demo.json" "$case_dir/before.json"
    ! (backfill_provenance demo) > /dev/null 2>&1 || fail 'tampered archive accepted'
    cmp -s -- "$case_dir/before.json" "$repo/metadata/provenance/demo.json" || fail 'provenance changed'
}

testsuite_main "$@"
