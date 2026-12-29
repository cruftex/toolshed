#!/usr/bin/env bash
# Discovery shares installer primitives. Sourcing only defines functions; entry points call `discovery_init`.
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/install.sh"
source "$_installer_library_dir/tool.sh"
source "$_installer_library_dir/records.sh"
source "$_installer_library_dir/provenance.sh"

# Like toolshed_init, but ignore installer-only overrides and capture each download's peer and certificates.
discovery_init() {
    toolshed_init
    unset TOOLSHED_OVERRIDE_TOOL_VERSION TOOLSHED_DISCOVER_VERSION
    _toolshed_capture_peer=1
    _discovery_timestamp=$(date -u +'%Y-%m-%dT%H:%M:%SZ')
}

github_release_info() {
    local repository=$1 tag_prefix=$2 output=$3 version
    _installer_download "https://api.github.com/repos/$repository/releases/latest" "$output.json"
    version=$(jq -er --arg p "$tag_prefix" 'select((.draft or .prerelease) | not) | .tag_name
        | select(startswith($p)) | ltrimstr($p)' "$output.json") || version=
    version_valid "$version" || _installer_fail 'Invalid release metadata'
    printf '%s\n' "$version" > "$output"
}
github_release_asset_digest() {
    local digest
    digest=$(jq -r --arg n "$2" '[.assets[] | select(.name == $n)] | if length == 1 then .[0].digest // "" else "" end' "$1.json")
    [[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || _installer_fail "Missing or invalid release digest for $2"
    printf '%s\n' "${digest#sha256:}"
}
# Store a license text once as <metadata>/license/<sha256>.txt, its short name in <sha256>.name.txt, in
# `record_metadata_dir` unless a metadata directory (`metadata_dirs`) already holds that file; set the variable
# named by the third argument to the digest.
store_license() {
    local _text=$1 _name=$2 _directory _digest _stored _temporary _file
    local -n _store_digest=$3
    _directory="$(record_metadata_dir)/license"
    [[ $_name =~ ^[a-z0-9][a-z0-9.+-]*$ ]] || _installer_fail "Invalid license name: $_name"
    [[ -n $(tr -d '[:space:]' < "$_text") ]] || _installer_fail 'Empty license text'
    _digest=$(sha256sum < "$_text")
    _digest=${_digest%% *}
    while IFS= read -r _file; do
        if [[ -e $_file/license/$_digest.name.txt ]]; then
            _stored=$(< "$_file/license/$_digest.name.txt")
            [[ $_stored == "$_name" ]] || _installer_fail "License $_digest already stored as $_stored"
        fi
        [[ ! -e $_file/license/$_digest.txt ]] || _installer_check_sha256 "$_file/license/$_digest.txt" "$_digest" ||
            _installer_fail "Stored license is corrupt: $_file/license/$_digest.txt"
    done < <(metadata_dirs)
    license_file "$_digest" txt > /dev/null && license_file "$_digest" name.txt > /dev/null &&
        { _store_digest=$_digest; return 0; }
    mkdir -p -- "$_directory"
    stage_directory _temporary "$_directory"
    if ! license_file "$_digest" txt > /dev/null; then
        cp -- "$_text" "$_temporary/text" && mv -f -- "$_temporary/text" "$_directory/$_digest.txt"
    fi
    if ! license_file "$_digest" name.txt > /dev/null; then
        printf '%s\n' "$_name" > "$_temporary/name" && mv -f -- "$_temporary/name" "$_directory/$_digest.name.txt"
    fi
    _store_digest=$_digest
}
# Store a license text deduplicated by SHA-256 and record it as the version's license artifact. A different text for
# a version whose license is already recorded fails (record_checksums never changes a digest).
record_license() {
    local name=$1 version=$2 text=$3 license=$4 digest
    store_license "$text" "$license" digest
    record_checksums "$name" "$version/license" "$digest"
}
# Record the license of the loaded tool: a tool_license hook, or the repository's license file at the tag.
record_tool_license() {
    local name=$1 version=$2 archive=${3:-} staging tag default='{tag}{version}'
    stage_directory staging
    if has_hook tool_license; then
        tool_license "$version" "$staging/license.txt" "$archive"
    else
        tag=$(tool_expand "${tool[license_tag]:-$default}" "$version")
        _installer_download "https://raw.githubusercontent.com/${tool[repo]}/$tag/${tool[license_file]}" "$staging/license.txt" ||
            _installer_fail "Cannot download the $name license."
    fi
    record_license "$name" "$version" "$staging/license.txt" "${tool[license]:?Missing license for $name}"
}

# Set `checksum` for URL from the tool's checksum source; a URL source also becomes the provenance.
publisher_checksum() {
    local url=$1 staging=$2 source=${tool[checksum]:-github} line extra
    case $source in
        github)
            checksum=$(github_release_asset_digest "$staging/release" "${url##*/}") ;;
        suffix:*)
            _installer_download "$url${source#suffix:}" "$staging/checksum"
            checksum=$(cat "$staging/checksum") ;;
        sha256sum:*)
            _installer_download "$url${source#sha256sum:}" "$staging/checksum"
            read -r checksum line extra < "$staging/checksum"
            [[ $line == "${url##*/}" && -z ${extra:-} ]] || _installer_fail "Invalid ${tool[name]} publisher checksum." ;;
        *) _installer_fail "Unsupported checksum source: $source" ;;
    esac
    [[ $checksum =~ ^[0-9a-f]{64}$ ]] || _installer_fail "Invalid ${tool[name]} publisher checksum."
    if [[ $source != github ]]; then
        provenance_url="$url${source#*:}"
        provenance_peer="$staging/checksum.peer"
    fi
}

# Extract a verified discovery download and validate it like the installer would.
validate_discovered() {
    local archive=$1 version=$2 platform=$3 staging=$4 binary root
    if [[ ${tool[kind]} == opt ]]; then
        mkdir -- "$staging/extracted"
        extract_package "$archive" "$staging/extracted" "$version" "$platform"
        tool_root "$staging/extracted" "$version" "$platform" root
        root="extracted/$root"
        ! has_hook tool_prepare || tool_prepare "$staging/$root"
        validate_tool "$staging/$root" "$version"
    else
        stage_tool_executable "$archive" "$(tool_expand "${tool[member]:-}" "$version" "$platform")" binary
        validate_tool "$binary" "$version"
    fi
}

# Print the version requested for discovery (`toolshed discover TOOL@VERSION`, TOOLSHED_DISCOVER_VERSION), or nothing
# for the latest release. Only tools with discover_version=yes accept one; it must be valid and in the tool's line.
requested_discovery_version() {
    local version=${TOOLSHED_DISCOVER_VERSION:-}
    [[ $version ]] || return 0
    [[ ${tool[discover_version]:-} == yes ]] || _installer_fail "${tool[name]} discovery cannot select a version."
    version_valid "$version" && [[ $version == "${tool[version_prefix]:-}"* ]] ||
        _installer_fail "Invalid ${tool[name]} version: $version"
    printf '%s\n' "$version"
}

# For a tool_latest hook of a platform-independent download (the same URL on every platform): record CHECKSUM as the
# publisher's digest of each platform's download.
discovered_everywhere() {
    local platform
    for platform in ${tool[platforms]}; do discovered[$platform]=$1; done
}

# Find the latest release, verify and cache its downloads, and record checksums, license and provenance.
discover_tool() {
    local name=$1 host platform url archive host_archive='' staging version checksum provenance_url provenance_peer
    local -a platforms=()
    local -A archive_url=()
    load_tool "$name"
    [[ ${tool[discover]:-} != none ]] || _installer_fail "$name has no discovery."
    requested_discovery_version > /dev/null
    if has_hook tool_discover; then
        tool_discover
        return
    fi
    host=$(platform_string)
    read -ra platforms <<< "${tool[platforms]}"
    [[ " ${platforms[*]} " == *" $host "* ]] || _installer_fail "$name discovery supports ${platforms[*]} only."
    _installer_require python3 jq sha256sum tar
    stage_directory staging
    # A tool_latest hook may set the publisher's digest and download URL per platform; a URL set here is recorded. It
    # may also set a platform's own checksum source (discovered_checksum_url and _peer) for its provenance.
    declare -gA discovered=() discovered_url=() discovered_checksum_url=() discovered_checksum_peer=()
    if has_hook tool_latest; then
        tool_latest "$staging"
    else
        github_release_info "${tool[repo]}" "${tool[tag]}" "$staging/release"
        version=$(cat "$staging/release")
        provenance_url="https://api.github.com/repos/${tool[repo]}/releases/latest"
        provenance_peer="$staging/release.json.peer"
    fi
    version_valid "${version:-}" || _installer_fail "Invalid $name release version: ${version:-}"
    ! has_hook tool_vars || tool_vars "$version"
    for platform in "${platforms[@]}"; do
        if [[ ${discovered_url[$platform]:-} ]]; then url=${discovered_url[$platform]}
        else url=$(tool_url "$version" "$platform"); fi
        if [[ ${discovered[$platform]:-} ]]; then checksum=${discovered[$platform]}
        else publisher_checksum "$url" "$staging"; fi
        check_recorded_checksums "$name" "$version/$platform" "$checksum" "${discovered_url[$platform]:-}"
        archive=$(tool_cache_path "$url" "$version" "$platform")
        download_verified "$url" "$checksum" "$archive" "$staging/archive-$platform"
        archive_url[$platform]=$url
        discovered[$platform]=$checksum
        if [[ $platform == "$host" ]]; then
            validate_discovered "$archive" "$version" "$platform" "$staging"
            host_archive=$archive
        fi
    done
    for platform in "${platforms[@]}"; do
        record_checksums "$name" "$version/$platform" "${discovered[$platform]}" "${discovered_url[$platform]:-}"
    done
    record_tool_license "$name" "$version" "$host_archive"
    ! has_hook tool_after_discovery || tool_after_discovery "$version"
    for platform in "${platforms[@]}"; do
        record_provenance "$name" "$version/$platform" "${discovered_checksum_url[$platform]:-$provenance_url}" \
            "${discovered_checksum_peer[$platform]:-$provenance_peer}" "${archive_url[$platform]}" "$staging/archive-$platform"
    done
    printf '%s\n' "$version"
}

# Record the archive download (`archive` in its provenance) of each recorded release of NAME that lacks one, or only
# of the newest with LATEST=latest: download every archive again into a staging directory, never the cache, verify it
# against the recorded SHA-256 and record the response's details (`record_provenance` without a checksum source).
# Releases without a recorded discovery time have no provenance and are skipped, as are components and scripted
# tools; rediscover those (with an empty download cache) instead.
backfill_provenance() {
    local name=$1 latest=${2:-} staging version platform key url checksum capture file entry
    local -a releases=()
    load_tool "$name"
    [[ ${tool[kind]} != scripted ]] || _installer_fail "$name has its own discovery; rediscover it instead."
    _installer_require jq sha256sum
    mapfile -t releases < <(artifact_rows "$name" |
        awk -F'|' '$2 ~ /^\/[a-z]+-[a-z0-9]+\/(binary|archive\/)/ {split($2, a, "/"); print $1 " " a[2]}' | sort -u)
    if [[ $latest == latest ]]; then
        version=$(printf '%s\n' "${releases[@]%% *}" | version_max)
        mapfile -t releases < <(printf '%s\n' "${releases[@]}" | awk -v v="$version" '$1 == v')
    fi
    stage_directory staging
    for entry in "${releases[@]}"; do
        read -r version platform <<< "$entry"
        key=$version/$platform
        while IFS= read -r file; do
            file="$file/provenance/$name.json"
            if [[ -f $file ]] && jq -e --arg key "$key" '.[$key] | has("archive")' "$file" > /dev/null 2>&1; then
                printf '%s %s: recorded\n' "$name" "$key"
                continue 2
            fi
        done < <(metadata_dirs)
        record_location "$name" "$key"
        if ! recorded_field 4 | grep -q .; then
            printf '%s %s: skipped, no discovery time recorded\n' "$name" "$key"
            continue
        fi
        ! has_hook tool_vars || tool_vars "$version"
        url=$(tool_url "$version" "$platform") || _installer_fail "No download URL for $name $key."
        checksum=$(tool_checksum "$version" "$platform") || _installer_fail "No recorded checksum for $name $key."
        capture="$staging/$version-$platform"
        download_verified "$url" "$checksum" "$capture.download" "$capture"
        rm -f -- "$capture.download"
        record_provenance "$name" "$key" '' '' "$url" "$capture"
        printf '%s %s: %s\n' "$name" "$key" \
            "$(jq -r '.["last-modified"][0] // "no last-modified"' "$capture.headers" 2> /dev/null || echo 'no headers')"
    done
}

# Download Adoptium's answer for the latest Temurin FEATURE JDK on PLATFORM into STAGING, and record it as PLATFORM's
# checksum source (`discovered_checksum_url`). Sets `adoptium_arch` (Adoptium's architecture name) and
# `adoptium_json` (the downloaded answer).
adoptium_release() {
    local feature=$1 platform=$2 staging=$3 api
    case $platform in
        linux-x64) adoptium_arch=x64 ;;
        linux-aarch64) adoptium_arch=aarch64 ;;
        *) _installer_fail "No Temurin architecture for $platform." ;;
    esac
    api="https://api.adoptium.net/v3/assets/latest/$feature/hotspot?architecture=$adoptium_arch&image_type=jdk&os=linux&vendor=eclipse"
    adoptium_json="$staging/release-$adoptium_arch.json"
    _installer_download "$api" "$adoptium_json"
    discovered_checksum_url[$platform]=$api
    discovered_checksum_peer[$platform]="$adoptium_json.peer"
    provenance_url=${provenance_url:-$api}
    provenance_peer=${provenance_peer:-$adoptium_json.peer}
}

# tool_latest for a Temurin JDK line FEATURE (java21, java25): the newest Linux JDK of each platform from Adoptium's
# API, one query per architecture; all platforms must agree on the release. Adoptium's `semver` cannot hold a fourth
# part (25.0.5.1+2 is 25.0.5+100000002), so the version comes from the numeric fields and must agree with
# `openjdk_version`, the release name, the package name and the download link. Archive names carry a build number, so
# the download URL is recorded with the checksum (`discovered_url`).
adoptium_latest() {
    local feature=$1 staging=$2 platform major minor security patch build openjdk release package link short checksum
    local first=''
    _installer_require jq
    for platform in ${tool[platforms]}; do
        adoptium_release "$feature" "$platform" "$staging"
        read -r major minor security patch build openjdk release package link checksum < <(jq -r --arg arch "$adoptium_arch" '
            [.[] | .binary as $b | select($b.image_type == "jdk" and $b.os == "linux" and $b.architecture == $arch
            and $b.heap_size == "normal")] | if length == 1 then .[0] else error("ambiguous") end
            | [.version.major, .version.minor, .version.security, (.version.patch // 0), .version.build,
               .version.openjdk_version, .release_name, .binary.package.name, .binary.package.link, .binary.package.checksum]
            | map(tostring) | join(" ")' "$adoptium_json") || true
        [[ ${major:-} == "$feature" && ${minor:-} =~ ^[0-9]+$ && ${security:-} =~ ^[0-9]+$ && ${patch:-} =~ ^[0-9]+$ &&
            ${build:-} =~ ^[0-9]+$ ]] || _installer_fail "Cannot identify Temurin Java $feature release."
        short=$(jdk_display_version "$major.$minor.$security.$patch")
        version=$(jdk_recorded_version "$short")
        [[ ($openjdk == "$short+$build" || $openjdk == "$short+$build-"*) && $release == "jdk-$short+$build" &&
            $package == "OpenJDK${feature}U-jdk_${adoptium_arch}_linux_hotspot_${short}_$build.tar.gz" &&
            $link == "https://github.com/adoptium/temurin$feature-binaries/releases/download/jdk-$short%2B$build/$package" &&
            $checksum =~ ^[0-9a-f]{64}$ ]] || _installer_fail 'Invalid Temurin release metadata.'
        [[ -z $first || $first == "$release" ]] ||
            _installer_fail "Temurin Java $feature releases differ between platforms: $first and $release."
        first=$release
        discovered[$platform]=$checksum
        discovered_url[$platform]=$link
    done
}

# tool_license for a Temurin JDK line FEATURE: write java.base's license from the verified ARCHIVE to OUTPUT.
adoptium_license() {
    local feature=$1 output=$2 archive=$3 root
    root=$(tar -tzf "$archive" 2> /dev/null | head -n 1) || true
    root=${root%%/*}
    [[ $root =~ ^jdk-$feature(\.[0-9]+){0,4}\+[0-9]+$ ]] || _installer_fail 'Unexpected Java archive layout.'
    tar -xzOf "$archive" "$root/legal/java.base/LICENSE" > "$output" || _installer_fail 'Cannot extract Java license.'
}

# tool_latest for a Maven release line: the newest stable LINE.N in Apache's metadata, or the requested version
# (requested_discovery_version), verified against its published SHA-512.
maven_latest() {
    local line=$1 staging=$2 requested current url published actual
    _installer_require sha512sum
    requested=$(requested_discovery_version) || exit
    _installer_download https://repo.maven.apache.org/maven2/org/apache/maven/apache-maven/maven-metadata.xml "$staging/metadata.xml"
    if [[ $requested ]]; then
        [[ $requested =~ ^${line//./\\.}\.(0|[1-9][0-9]*)$ ]] || _installer_fail "Maven $requested is not in the $line line."
        grep -qF "<version>$requested</version>" "$staging/metadata.xml" ||
            _installer_fail "Maven $requested is not in Apache's release metadata."
        version=$requested
    else
        version=$(grep -oE "<version>${line//./\\.}\.(0|[1-9][0-9]*)</version>" "$staging/metadata.xml" |
            sed -E 's#</?version>##g' | sort -t. -k3,3n | tail -n 1)
        [[ $version ]] || _installer_fail "No stable Maven release found for $line."
        current=$(complete_versions linux-x64 | awk '{print $1}' | version_max)
        [[ -z $current || $current == "$line."* ]] || _installer_fail "Invalid recorded Maven $line version: $current"
        [[ -z $current ]] || (( ${version##*.} >= ${current##*.} )) ||
            _installer_fail "Release metadata would go back from recorded Maven $current."
    fi
    url=$(tool_url "$version" linux-x64)
    _installer_download "$url.sha512" "$staging/checksum"
    published=$(cat "$staging/checksum")
    [[ $published =~ ^[0-9a-f]{128}$ ]] || _installer_fail 'Invalid Apache SHA-512.'
    _installer_download "$url" "$staging/archive"
    actual=$(sha512sum < "$staging/archive")
    [[ ${actual%% *} == "$published" ]] || _installer_fail 'Apache SHA-512 verification failed.'
    actual=$(sha256sum < "$staging/archive")
    discovered_everywhere "${actual%% *}"
    provenance_url="$url.sha512"
    provenance_peer="$staging/checksum.peer"
}

# tool_latest for a Node.js release line: the newest vLINE.x in nodejs.org's release index, or the requested version
# (requested_discovery_version), with each platform's SHA-256 from the release's SHASUMS256.txt. The generic flow
# then downloads, verifies and validates the archives.
node_latest() {
    local line=$1 staging=$2 requested current platform url checksum
    requested=$(requested_discovery_version) || exit
    _installer_download https://nodejs.org/dist/index.json "$staging/index.json"
    if [[ $requested ]]; then
        jq -e --arg v "v$requested" 'any(.[]; .version == $v)' "$staging/index.json" > /dev/null ||
            _installer_fail "Node.js $requested is not in the release index."
        version=$requested
    else
        version=$(jq -r --arg p "v$line." '.[].version | select(startswith($p)) | ltrimstr("v")' "$staging/index.json" |
            while IFS= read -r version; do ! version_valid "$version" || printf '%s\n' "$version"; done | version_max)
        [[ $version ]] || _installer_fail "No Node.js $line release found."
        current=$(complete_versions linux-x64 | awk '{print $1}' | version_max)
        [[ -z $current || $(printf '%s\n' "$current" "$version" | version_max) == "$version" ]] ||
            _installer_fail "Release index would go back from recorded Node.js $current."
    fi
    [[ $version == "$line".* ]] || _installer_fail "Node.js $version is not in the $line line."
    url=$(tool_url "$version" linux-x64)
    _installer_download "${url%/*}/SHASUMS256.txt" "$staging/SHASUMS256.txt"
    for platform in ${tool[platforms]}; do
        url=$(tool_url "$version" "$platform")
        checksum=$(awk -v file="${url##*/}" '$2 == file {print $1}' "$staging/SHASUMS256.txt")
        [[ $checksum =~ ^[0-9a-f]{64}$ ]] || _installer_fail "Invalid Node.js checksum for ${url##*/}."
        discovered[$platform]=$checksum
    done
    provenance_url="${url%/*}/SHASUMS256.txt"
    provenance_peer="$staging/SHASUMS256.txt.peer"
}

# tool_license for a Node.js line: the LICENSE file at the root of the verified archive of the host platform, the one
# discover_tool passes (it lists bundled licenses).
node_license() {
    local version=$1 output=$2 archive=$3 root
    root=$(tool_expand "${tool[root]}" "$version" "$(platform_string)")
    tar -xzOf "$archive" "$root/LICENSE" > "$output" || _installer_fail "Cannot read the Node.js $version license."
}
