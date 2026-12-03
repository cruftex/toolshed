#!/usr/bin/env bash
# Run top-level entry points as whole scripts, so a missing toolshed_init (env, cleanup traps) fails a test.
set -euo pipefail
source <(knockout.sh fn-suite)
source "$TESTSUITE_DIR/lib/helpers.sh"
repository=$(cd -- "$TESTSUITE_DIR/../.." && pwd)

t_nvm_install_prepares_archive_and_cleans_up_on_failure() {
    echo "# an NVM install without a cached archive reads lib/env.sh (via HOME), clones NVM, and removes the staged clone when git fails"
    local output status=0
    case_dir=$(mktemp -d "${TMPDIR:-/tmp}/toolshed test.XXXXXXXX")
    trap 'rm -rf -- "$case_dir"' EXIT
    mkdir -p -- "$case_dir/home" "$case_dir/stub"
    printf '#!/bin/sh\necho "stub git: $*" >&2\nexit 1\n' > "$case_dir/stub/git"
    chmod +x -- "$case_dir/stub/git"
    cd -- "$case_dir"
    output=$(HOME="$case_dir/home" PATH="$case_dir/stub:$PATH" "$repository/lib/install-tool.sh" nvm 2>&1) || status=$?
    (( status != 0 )) || fail 'stub git clone did not fail the install'
    [[ $output != *'unbound variable'* ]] || fail "env not loaded: $output"
    [[ $output == *'stub git: clone --mirror'* ]] || fail "did not reach the clone: $output"
    [[ -d $case_dir/home/.cache/toolshed/downloads ]] || fail 'download cache from env not created'
    [[ ! -e $case_dir/home/.cache/toolshed/nvm-git ]] || fail 'failed clone promoted to NVM Git cache'
    [[ ! -e $case_dir/home/.nvm ]] || fail 'NVM installed without an archive'
    local leftovers
    leftovers=$(find "$case_dir/home/.cache/toolshed" -maxdepth 1 -name 'dev-environment.*')
    [[ -z $leftovers ]] || fail "staging directory left behind: $leftovers"
}

t_exported_values_override_env_defaults() {
    echo "# env only supplies defaults: exported TOOLSHED_* values win, empty ones fall back to the default"
    local output
    case_dir=$(mktemp -d "${TMPDIR:-/tmp}/toolshed test.XXXXXXXX")
    trap 'rm -rf -- "$case_dir"' EXIT
    mkdir -p -- "$case_dir/home"
    output=$(HOME="$case_dir/home" TOOLSHED_BIN_DIR="$case_dir/exported bin" TOOLSHED_OPT_DIR='' bash -c '
        source "$1/lib/install.sh"
        toolshed_init
        printf "%s\n" "$TOOLSHED_BIN_DIR" "$TOOLSHED_OPT_DIR" "$TOOLSHED_STATE_DIR"' _ "$repository")
    assert_eq "$output" "$case_dir/exported bin
$case_dir/home/.toolshed/opt
$case_dir/home/.local/state/toolshed" directories
    output=$(HOME="$case_dir/home" TOOLSHED_BIN_DIR="$case_dir/exported bin" PATH="$case_dir/exported bin:$PATH" \
        "$repository/lib/install-tool.sh" toolshed)
    [[ -L $case_dir/exported\ bin/toolshed && ! -e $case_dir/home/.local/bin/toolshed ]] || fail "override not used: $output"
}

t_install_warns_once_when_bin_dir_is_not_on_path() {
    echo "# toolshed install and install-tool.sh warn once on stderr when the bin dir is off PATH, not when it is on"
    local errors
    case_dir=$(mktemp -d "${TMPDIR:-/tmp}/toolshed test.XXXXXXXX")
    trap 'rm -rf -- "$case_dir"' EXIT
    mkdir -p -- "$case_dir/home"
    errors=$(HOME="$case_dir/home" "$repository/bin/toolshed" install toolshed toolshed 2>&1 >/dev/null)
    assert_eq "$(grep -c 'is not on your PATH' <<< "$errors")" 1 'toolshed install warnings'
    [[ $errors == *"export PATH=\"\$HOME/.local/bin:\$PATH\""* ]] || fail "no command offered: $errors"
    errors=$(HOME="$case_dir/home" "$repository/lib/install-tool.sh" toolshed 2>&1 >/dev/null)
    assert_eq "$(grep -c 'is not on your PATH' <<< "$errors")" 1 'install-tool.sh warnings'
    errors=$(HOME="$case_dir/home" PATH="$case_dir/home/.local/bin:$PATH" "$repository/bin/toolshed" install toolshed 2>&1 >/dev/null)
    assert_eq "$errors" '' 'warning with bin dir on PATH'
}

# Copy the working tree (tracked and untracked, not ignored) into a fresh Git repository in $clone.
release_clone() {
    case_dir=$(mktemp -d "${TMPDIR:-/tmp}/toolshed test.XXXXXXXX")
    trap 'rm -rf -- "$case_dir"' EXIT
    clone="$case_dir/clone with spaces"
    mkdir -p -- "$clone" "$case_dir/home"
    (cd -- "$repository" && git ls-files -z -co --exclude-standard | xargs -0 tar -cf - --ignore-failed-read 2>/dev/null) |
        tar -C "$clone" -xf -
    git -C "$clone" init -q
    git -C "$clone" add -A
    GIT_COMMITTER_DATE='2026-11-19T10:59:00+02:00' git -C "$clone" -c user.name=t -c user.email=t@example.invalid \
        commit -q -m release
}

t_build_creates_install_only_release() {
    echo "# scripts/build.sh packs only install files into output/<commit time in UTC>/toolshed.tar.*, with valid .sha256 files"
    local output name=toolshed listing out
    release_clone
    out="$clone/output/2026.11.19.08"
    cd -- "$case_dir"
    assert_eq "$("$clone/bin/toolshed" version)" "2026.11.19.08-$(git -C "$clone" rev-parse --short HEAD)" \
        'checkout version'
    output=$(HOME="$case_dir/home" "$clone/scripts/build.sh" 2>&1) || fail "build failed: $output"
    [[ -f $out/$name.tar.gz && -f $out/$name.tar.zst ]] || fail "missing archive: $output"
    (cd -- "$out" && sha256sum -c --quiet "$name.tar.gz.sha256" "$name.tar.zst.sha256") ||
        fail 'checksum file does not match'
    listing=$(tar -tzf "$out/$name.tar.gz")
    local path
    for path in LICENSE bin/toolshed lib/install-tool.sh lib/env.sh VERSION tools/yq.sh metadata/artifacts/yq.psv; do
        grep -qxF "$name/$path" <<< "$listing" || fail "missing $path"
    done
    for path in lib/update.sh lib/provenance.sh lib/discover-tool.sh lib/artifact_metadata.py AGENTS.md CONTRIBUTING.md scripts/ \
        tests/ .github/ metadata/provenance/; do
        ! grep -q "^$name/$path" <<< "$listing" || fail "unexpected $path"
    done
    mkdir -p -- "$case_dir/extracted"
    tar -C "$case_dir/extracted" -xzf "$out/$name.tar.gz"
    assert_eq "$("$case_dir/extracted/$name/bin/toolshed" version)" 2026.11.19.08 version
    local status=0
    output=$(HOME="$case_dir/home" "$case_dir/extracted/$name/bin/toolshed" discover 2>&1) || status=$?
    (( status == 1 )) && [[ $output == *'Discovery is not part of this release'* ]] || fail "discover: $output"
    # Same commit, same bytes.
    cp -- "$out/$name.tar.gz" "$case_dir/first.tar.gz"
    HOME="$case_dir/home" "$clone/scripts/build.sh" > /dev/null 2>&1 || fail 'rebuild failed'
    cmp -s -- "$case_dir/first.tar.gz" "$out/$name.tar.gz" || fail 'build is not reproducible'
}

t_build_prunes_only_tools_with_release_versions() {
    echo "# a release keeps every recorded version, except the newest release_versions of tools that set it"
    local name=toolshed output version archive
    release_clone
    archive="$clone/output/2026.11.19.08/$name.tar.gz"
    cd -- "$case_dir"
    printf 'kind=bin\nrelease_versions=2\n' > "$clone/tools/fast.sh"
    printf 'kind=bin\n' > "$clone/tools/slow.sh"
    for table in fast slow; do
        printf 'version|artifact|sha256|discovered_at\n' > "$clone/metadata/artifacts/$table.psv"
        for version in 1.9.0 1.10.0 1.2.0 1.3.0; do
            printf '%s|/linux-x64/binary|%s|\n' "$version" "$(printf 'f%.0s' {1..64})" >> "$clone/metadata/artifacts/$table.psv"
        done
    done
    git -C "$clone" add -A
    GIT_COMMITTER_DATE='2026-11-19T10:59:00+02:00' git -C "$clone" -c user.name=t -c user.email=t@example.invalid \
        commit -q -m tables
    output=$(HOME="$case_dir/home" "$clone/scripts/build.sh" 2>&1) || fail "build failed: $output"
    [[ $output == *'fast.psv: 4 -> 2 versions'* && $output != *slow.psv* ]] || fail "unexpected pruning: $output"
    assert_eq "$(tar -xzOf "$archive" "$name/metadata/artifacts/fast.psv" | awk -F'|' 'NR > 1 {print $1}' |
        paste -sd' ')" '1.9.0 1.10.0' 'pruned table'
    assert_eq "$(tar -xzOf "$archive" "$name/metadata/artifacts/slow.psv" | awk 'NR > 1' | wc -l)" 4 \
        'complete table'
}

t_build_refuses_changes_unless_dirty() {
    echo "# scripts/build.sh refuses uncommitted changes; --dirty takes the working tree and marks the result"
    local output status=0 name=toolshed archive
    release_clone
    archive="$clone/output/2026.11.19.08-dirty/$name.tar.gz"
    cd -- "$case_dir"
    printf '# changed\n' >> "$clone/tools/yq.sh"
    printf 'kind=bin\n' > "$clone/tools/extra.sh"
    output=$(HOME="$case_dir/home" "$clone/scripts/build.sh" 2>&1) || status=$?
    (( status != 0 )) && [[ $output == *'Uncommitted changes'* ]] || fail "dirty tree accepted: $output"
    [[ ! -e $clone/output ]] || fail 'refused build wrote output'
    [[ $("$clone/bin/toolshed" version) == 2026.11.19.08-*-dirty ]] || fail 'checkout version not marked dirty'
    output=$(HOME="$case_dir/home" "$clone/scripts/build.sh" --dirty 2>&1) || fail "dirty build failed: $output"
    # Capture first: grep -q in a pipe can stop tar with SIGPIPE, which pipefail reports as a failure.
    local listing
    listing=$(tar -tzf "$archive")
    grep -qxF "$name/tools/extra.sh" <<< "$listing" || fail 'untracked file missing'
    [[ $(tar -xzOf "$archive" "$name/tools/yq.sh") == *$'\n# changed' ]] || fail 'modification missing'
    assert_eq "$(tar -xzOf "$archive" "$name/VERSION")" 2026.11.19.08-dirty VERSION
}

testsuite_main "$@"
