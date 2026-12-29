#!/usr/bin/env bash
# Unit tests for the download URL and package root of a loaded descriptor (lib/tool.sh).
set -euo pipefail
source <(knockout.sh fn-suite)
source "$TESTSUITE_DIR/../../lib/install.sh"
source "$TESTSUITE_DIR/../../lib/tool.sh"
source "$TESTSUITE_DIR/lib/helpers.sh"

# setup_repo, then load demo's settings with the extra descriptor LINES, and record a URL for 2.0.0.
setup_tool() {
    setup_repo
    TOOLSHED_OPT_DIR="$case_dir/opt"
    printf '%s\n' "$@" >> "$repo/tools/demo.sh"
    printf 'version|artifact|sha256|discovered_at|url\n' > "$repo/metadata/artifacts/demo.psv"
    printf '1.2.9|/linux-x64/archive/tar.gz|%s||\n' "$(printf '1%.0s' {1..64})" >> "$repo/metadata/artifacts/demo.psv"
    printf '2.0.0|/linux-x64/archive/tar.gz|%s||https://example.com/demo-2.0.0%%2B7.tar.gz\n' "$(printf '2%.0s' {1..64})" \
        >> "$repo/metadata/artifacts/demo.psv"
    tool_settings demo
}

t_recorded_url_wins_over_template() {
    echo "# a URL recorded for the version and platform is used; other versions expand the template"
    setup_tool "url='https://example.com/{version}/demo-{platform}.tar.gz'"
    assert_eq "$(tool_url 2.0.0 linux-x64)" 'https://example.com/demo-2.0.0%2B7.tar.gz' recorded
    assert_eq "$(tool_url 1.2.9 linux-x64)" 'https://example.com/1.2.9/demo-linux-x64.tar.gz' template
    assert_eq "$(tool_url 3.0.0 linux-x64)" 'https://example.com/3.0.0/demo-linux-x64.tar.gz' unrecorded
}

t_url_recorded_requires_a_row() {
    echo "# url=recorded fails without a recorded URL instead of guessing one"
    setup_tool url=recorded
    assert_eq "$(tool_url 2.0.0 linux-x64)" 'https://example.com/demo-2.0.0%2B7.tar.gz' recorded
    local error
    error=$( (tool_url 1.2.9 linux-x64) 2>&1) && fail 'empty URL accepted'
    [[ $error == *'No recorded URL for demo 1.2.9/linux-x64'* ]] || fail "unexpected error: $error"
    ! (tool_url 2.0.0 darwin-aarch64) 2>/dev/null || fail 'other platform accepted'
}

t_root_star_finds_the_single_top_level_directory() {
    echo "# root='*' is the one top-level directory of the extracted archive"
    setup_tool "root='*'"
    local root
    mkdir -p -- "$case_dir/x/jdk 8u514-b01/bin"
    tool_root "$case_dir/x" 8.0.514 linux-x64 root
    assert_eq "$root" 'jdk 8u514-b01' root
}

# LAYOUT of the extracted archive that root='*' rejects: nothing, two directories, a single file, a symbolic link, a
# directory next to a hidden file.
d_root_star_rejects() {
    printf '%s\n' empty two file link dot
}

t_root_star_rejects() {
    echo "# root='*' fails for the $1 layout"
    setup_tool "root='*'"
    local root x="$case_dir/x"
    mkdir -p -- "$x"
    case $1 in
        empty) ;;
        two) mkdir -p -- "$x/a" "$x/b" ;;
        file) touch -- "$x/a" ;;
        link) ln -s -- /tmp "$x/a" ;;
        dot) mkdir -p -- "$x/a"; touch -- "$x/.hidden" ;;
        *) fail "unknown layout: $*" ;;
    esac
    ! (tool_root "$x" 1.0.0 linux-x64 root) 2>/dev/null || fail "$1 layout accepted"
}

t_root_template_is_expanded_and_checked() {
    echo "# a root template is expanded and must exist"
    setup_tool "root='demo-{version}'"
    local root
    mkdir -p -- "$case_dir/x/demo-1.2.9"
    tool_root "$case_dir/x" 1.2.9 linux-x64 root
    assert_eq "$root" demo-1.2.9 root
    ! (tool_root "$case_dir/x" 1.3.0 linux-x64 root) 2>/dev/null || fail 'missing root accepted'
}

t_license_line_names_the_text_or_its_digest() {
    echo "# the license name is printed with the text's path in a checkout, its digest in a release, nothing if unnamed"
    setup_repo
    local digest
    digest=$(printf '4%.0s' {1..64})
    printf '1.2.9|/license|%s|\n' "$digest" >> "$repo/metadata/artifacts/demo.psv"
    tool_settings demo
    assert_eq "$(print_tool_license 1.2.9)" '' 'no name file'
    mkdir -p -- "$repo/metadata/license"
    printf 'mit\n' > "$repo/metadata/license/$digest.name.txt"
    assert_eq "$(print_tool_license 1.2.9)" "License: mit (sha256 $digest)" release
    printf 'MIT License\n' > "$repo/metadata/license/$digest.txt"
    assert_eq "$(print_tool_license 1.2.9)" "License: mit (metadata/license/$digest.txt)" checkout
    assert_eq "$(print_tool_license 1.2.10)" '' 'no license row'
}

t_extract_package_handles_zip_and_tar() {
    echo "# extract_package unpacks a zip (archive=zip, keeping executable bits) or a gzip tar"
    setup_tool archive=zip
    mkdir -p -- "$case_dir/src/pkg-1.0/bin" "$case_dir/zip" "$case_dir/tar"
    printf '#!/bin/sh\n' > "$case_dir/src/pkg-1.0/bin/run"
    chmod +x -- "$case_dir/src/pkg-1.0/bin/run"
    (cd -- "$case_dir/src" && zip -qr ../pkg.zip pkg-1.0 && tar -czf ../pkg.tar.gz pkg-1.0)
    extract_package "$case_dir/pkg.zip" "$case_dir/zip"
    [[ -x $case_dir/zip/pkg-1.0/bin/run ]] || fail 'zip member missing or not executable'
    tool[archive]=tar.gz
    extract_package "$case_dir/pkg.tar.gz" "$case_dir/tar"
    [[ -x $case_dir/tar/pkg-1.0/bin/run ]] || fail 'tar member missing'
    printf 'junk' > "$case_dir/bad.tar.gz"
    ! (extract_package "$case_dir/bad.tar.gz" "$case_dir/tar") 2> /dev/null || fail 'corrupt archive accepted'
}

t_root_dot_is_the_archive_top_level() {
    echo "# root=. takes an archive whose files sit at its top level (pnpm) as the package root"
    setup_tool root=.
    mkdir -p -- "$case_dir/extracted/dist"
    local root
    tool_root "$case_dir/extracted" 1.0.0 linux-x64 root
    assert_eq "$root" . root
}

t_cache_path_is_per_version_with_cache_versioned() {
    echo "# cache=versioned keeps each version's download of an unversioned URL apart; otherwise the URL decides"
    setup_tool
    TOOLSHED_DOWNLOAD_DIR="$case_dir/cache dir"
    local url=https://example.com/files/demo.so
    assert_eq "$(tool_cache_path "$url" 1.2.9 linux-x64)" "$case_dir/cache dir/linux-x64/example.com/files/demo.so" plain
    tool[cache]=versioned
    assert_eq "$(tool_cache_path "$url" 1.2.9 linux-x64)" \
        "$case_dir/cache dir/linux-x64/example.com/files/1.2.9/demo.so" versioned
    assert_eq "$(tool_cache_path "$url" 1.2.10 linux-aarch64)" \
        "$case_dir/cache dir/linux-aarch64/example.com/files/1.2.10/demo.so" 'other version and platform'
    ! (tool_cache_path "$url" ../1.2.9 linux-x64) 2> /dev/null || fail 'invalid version accepted'
}

t_extract_package_stages_a_binary_as_its_member() {
    echo "# archive=binary stages the download itself, readable and not executable, under the expanded member name"
    setup_tool archive=binary "member='lib-{platform}.so'" "platform_names='linux-x64=amd64'"
    mkdir -p -- "$case_dir/staged"
    printf 'library' > "$case_dir/download"
    chmod 0755 -- "$case_dir/download"
    extract_package "$case_dir/download" "$case_dir/staged" 1.2.9 linux-x64
    assert_eq "$(< "$case_dir/staged/lib-amd64.so")" library content
    assert_eq "$(stat -c %a -- "$case_dir/staged/lib-amd64.so")" 644 mode
    tool[member]='../{platform}.so'
    ! (extract_package "$case_dir/download" "$case_dir/staged" 1.2.9 linux-x64) 2> /dev/null ||
        fail 'member outside the package accepted'
}

# setup_repo with hsdis 2026.08.21 (the given LIBRARY content) and a JDK in "$jdk" (paths with spaces).
setup_hsdis() {
    setup_repo
    TOOLSHED_OPT_DIR="$case_dir/o p t"
    TOOLSHED_STATE_DIR="$case_dir/state"
    library=$(hsdis_library)
    mkdir -p -- "$TOOLSHED_OPT_DIR/hsdis/2026.08.21" "$TOOLSHED_OPT_DIR/java25/25.0.5.1/lib" "$TOOLSHED_STATE_DIR/installed"
    printf '%s' "${1:-library}" > "$TOOLSHED_OPT_DIR/hsdis/2026.08.21/$library"
    jdk="$TOOLSHED_OPT_DIR/java25/25.0.5.1"
}

t_link_hsdis_links_the_plugin_into_jdks() {
    echo "# link_hsdis links hsdis into the JDK's lib, re-points an older hsdis link, and keeps foreign files"
    setup_hsdis
    link_hsdis "$jdk" > /dev/null
    [[ ! -e $jdk/lib/$library && ! -L $jdk/lib/$library ]] || fail 'linked without an installed hsdis'
    printf '2026.08.21\n' > "$TOOLSHED_STATE_DIR/installed/hsdis"
    assert_eq "$(link_hsdis "$jdk")" "hsdis: linked into $jdk" message
    assert_eq "$(readlink -- "$jdk/lib/$library")" "$TOOLSHED_OPT_DIR/hsdis/2026.08.21/$library" 'installed record'
    assert_eq "$(link_hsdis "$jdk")" '' 'repeat'
    mkdir -p -- "$TOOLSHED_OPT_DIR/hsdis/2026.10.02"
    printf 'newer' > "$TOOLSHED_OPT_DIR/hsdis/2026.10.02/$library"
    link_hsdis_into_jdks 2026.10.02 > /dev/null
    assert_eq "$(readlink -- "$jdk/lib/$library")" "$TOOLSHED_OPT_DIR/hsdis/2026.10.02/$library" 'explicit version'
    link_hsdis "$jdk" 2027.01.01 > /dev/null
    assert_eq "$(readlink -- "$jdk/lib/$library")" "$TOOLSHED_OPT_DIR/hsdis/2026.10.02/$library" 'missing version'
    ln -sfn -- /elsewhere/plugin.so "$jdk/lib/$library"
    link_hsdis "$jdk" 2> /dev/null
    assert_eq "$(readlink -- "$jdk/lib/$library")" /elsewhere/plugin.so 'foreign link'
    rm -- "$jdk/lib/$library"
    printf 'own' > "$jdk/lib/$library"
    link_hsdis "$jdk" 2> /dev/null
    [[ -f $jdk/lib/$library && ! -L $jdk/lib/$library ]] || fail 'foreign file replaced'
    assert_eq "$(find "$jdk/lib" -name '.hsdis.*' | wc -l)" 0 'temporary links left'
}

t_hsdis_validation_requires_the_plugin_entry_point() {
    echo "# the hsdis descriptor accepts an ELF library with decode_instructions_virtual and rejects anything else"
    setup_hsdis $'\x7fELF..decode_instructions_virtual..'
    cp -- "$TESTSUITE_DIR/../../tools/hsdis.sh" "$repo/tools/hsdis.sh"
    load_tool hsdis
    tool_validate "$TOOLSHED_OPT_DIR/hsdis/2026.08.21" 2026.08.21 || fail 'plugin rejected'
    printf '\x7fELF..decode_instructions..' > "$TOOLSHED_OPT_DIR/hsdis/2026.08.21/$library"
    ! tool_validate "$TOOLSHED_OPT_DIR/hsdis/2026.08.21" 2026.08.21 || fail 'library without entry point accepted'
    printf 'text decode_instructions_virtual' > "$TOOLSHED_OPT_DIR/hsdis/2026.08.21/$library"
    ! tool_validate "$TOOLSHED_OPT_DIR/hsdis/2026.08.21" 2026.08.21 || fail 'non-ELF file accepted'
}

testsuite_main "$@"
