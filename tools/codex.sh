kind=scripted
category='AI coding assistants'
description='Use OpenAI’s Codex CLI to navigate a repository, edit code, and run commands.'
tags='ai coding'
strategy='Two verified executables in bin'
repo=openai/codex
tag=rust-v
components=host=codex-code-mode-host
platforms='linux-x64 linux-aarch64'
platform_names='linux-x64=x86_64-unknown-linux-musl linux-aarch64=aarch64-unknown-linux-musl'
license=apache-2.0
release_versions=3

# Codex ships two executables, each in its own archive: codex and the code mode host (component "host"). The archive
# of NAME for VERSION on PLATFORM holds the executable NAME-TARGET (`codex_member`), TARGET a Rust musl target triple.
codex_url() {
    printf 'https://github.com/openai/codex/releases/download/rust-v%s/%s.tar.gz' "$1" "$(codex_member "$2" "$3")"
}

codex_member() {
    printf '%s-%s' "$1" "$(tool_expand '{platform}' '' "$2")"
}

tool_install() {
    local version platform name component url archive binary
    local -A archive_sha256=() binary_sha256=() staged=()
    version=$(select_tool_version "$@")
    platform=$(platform_string)
    for name in codex codex-code-mode-host; do
        component=''
        [[ $name == codex ]] || component=host
        archive_sha256[$name]=$(tool_checksum "$version" "$platform" "$component") ||
            _installer_fail "No pinned $name checksum for $version/$platform."
        url=$(codex_url "$version" "$name" "$platform")
        archive=$(cache_path "$url")
        download_verified "$url" "${archive_sha256[$name]}" "$archive"
        extract_tar_member "$archive" "$(codex_member "$name" "$platform")" binary
        binary_sha256[$name]=$(sha256sum < "$binary")
        binary_sha256[$name]=${binary_sha256[$name]%% *}
        if ! binary_is_installed "$name" "${binary_sha256[$name]}"; then
            replaces_other_version || warn_if_modified "$name" "${binary_sha256[$name]}"
            staged[$name]=$binary
        fi
    done
    [[ -z ${staged[codex]:-} ]] || verify_version "${staged[codex]}" "codex-cli $version"
    for name in codex-code-mode-host codex; do
        if [[ ${staged[$name]:-} ]]; then install_binary "${staged[$name]}" "$name"; else link_binary "$name"; fi
    done
    printf 'Codex %s and code mode host are installed in %s\n' "$version" "$TOOLSHED_EXEC_DIR"
    print_tool_license "$version"
}

# Verify both executables against the verified archives (`toolshed version codex`).
tool_verify() {
    local version=$1 platform name component checksum url archive binary digest
    platform=$(platform_string)
    for name in codex codex-code-mode-host; do
        component=''
        [[ $name == codex ]] || component=host
        checksum=$(tool_checksum "$version" "$platform" "$component") ||
            _installer_fail "No pinned $name checksum for $version/$platform."
        url=$(codex_url "$version" "$name" "$platform")
        archive=$(cache_path "$url")
        [[ -f $archive || -z ${TOOLSHED_OFFLINE:-} ]] ||
            _installer_fail "Cannot verify $name $version offline: its download is not cached."
        download_verified "$url" "$checksum" "$archive"
        extract_tar_member "$archive" "$(codex_member "$name" "$platform")" binary
        digest=$(sha256sum < "$binary")
        binary_is_installed "$name" "${digest%% *}" ||
            _installer_fail "$TOOLSHED_EXEC_DIR/$name is not the verified $name $version; toolshed install --force-update codex reinstalls it."
    done
    verify_version "$TOOLSHED_EXEC_DIR/codex" "codex-cli $version"
}

# Discovery downloads and verifies every platform's archives and runs the host's codex.
tool_discover() {
    local version staging name platform host key url archive binary
    local -A checksums=()
    _installer_require python3 jq tar sha256sum
    host=$(platform_string)
    [[ " ${tool[platforms]} " == *" $host "* ]] || _installer_fail "Codex discovery supports ${tool[platforms]} only."
    stage_directory staging
    github_release_info openai/codex rust-v "$staging/release"
    version=$(cat "$staging/release")
    for platform in ${tool[platforms]}; do
        for name in codex codex-code-mode-host; do
            key="$name $platform"
            url=$(codex_url "$version" "$name" "$platform")
            checksums[$key]=$(github_release_asset_digest "$staging/release" "${url##*/}")
            archive=$(cache_path "$url")
            download_verified "$url" "${checksums[$key]}" "$archive" "$staging/archive-$name-$platform"
            if [[ $platform == "$host" ]]; then
                extract_tar_member "$archive" "$(codex_member "$name" "$platform")" binary
                [[ $name != codex ]] || verify_version "$binary" "codex-cli $version"
            fi
            check_recorded_checksums "$name" "$version/$platform" "${checksums[$key]}"
        done
    done
    for platform in ${tool[platforms]}; do
        for name in codex codex-code-mode-host; do
            record_checksums "$name" "$version/$platform" "${checksums[$name $platform]}"
        done
    done
    for name in codex codex-code-mode-host; do
        record_tool_license "$name" "$version"
    done
    for platform in ${tool[platforms]}; do
        for name in codex codex-code-mode-host; do
            record_provenance "$name" "$version/$platform" "https://api.github.com/repos/openai/codex/releases/latest" \
                "$staging/release.json.peer" "$(codex_url "$version" "$name" "$platform")" "$staging/archive-$name-$platform"
        done
    done
    printf '%s\n' "$version"
}
