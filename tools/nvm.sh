kind=scripted
category='Languages and runtimes'
description='Install Node.js releases and switch between them in the current shell.'
tags='javascript version-management'
strategy='Verified Git archive in the NVM directory'
detect=nvm
discover=none
license=mit

# NVM publishes no checksummed tarball: build the pinned archive with `git archive` from a mirror of the repository,
# after checking the annotated tag and commit pinned in metadata/nvm.sh, and verify it against the recorded SHA-256.
# The mirror (TOOLSHED_NVM_GIT_DIR) is cloned once; with the archive cached, installs need no network.
nvm_prepare_archive() {
    local version=$1 checksum=$2 archive=$3 mirror staging bundle_stage
    _installer_require git tar
    mkdir -p -- "$(dirname -- "$TOOLSHED_NVM_GIT_DIR")" "$(dirname -- "$archive")"
    mirror=$TOOLSHED_NVM_GIT_DIR
    if [[ ! -e $mirror ]]; then
        stage_directory staging "$(dirname -- "$TOOLSHED_NVM_GIT_DIR")"
        git clone --mirror https://github.com/nvm-sh/nvm.git "$staging/mirror" || _installer_fail 'Cannot clone NVM.'
        mirror="$staging/mirror"
    fi
    [[ $(git -C "$mirror" rev-parse "refs/tags/v$version") == "${git_tag[$version]}" ]] ||
        _installer_fail 'NVM tag object does not match pin.'
    [[ $(git -C "$mirror" rev-parse "refs/tags/v$version^{}") == "${git_commit[$version]}" ]] ||
        _installer_fail 'NVM tag does not match pinned commit.'
    stage_directory bundle_stage "$(dirname -- "$archive")"
    git -C "$mirror" archive --format=tar.gz --prefix="nvm-$version/" "${git_commit[$version]}" \
        --output "$bundle_stage/archive" || _installer_fail 'Cannot create NVM archive.'
    verify_sha256 "$bundle_stage/archive" "$checksum"
    if [[ $mirror != "$TOOLSHED_NVM_GIT_DIR" ]]; then
        [[ ! -e $TOOLSHED_NVM_GIT_DIR && ! -L $TOOLSHED_NVM_GIT_DIR ]] ||
            _installer_fail 'NVM Git cache appeared during staging.'
        mv -T -- "$mirror" "$TOOLSHED_NVM_GIT_DIR"
    fi
    [[ ! -e $archive && ! -L $archive ]] || _installer_fail 'NVM archive appeared during staging.'
    mv -T -- "$bundle_stage/archive" "$archive"
}

tool_install() {
    local version platform checksum actual archive legacy staging staged_version
    local -A git_commit=() git_tag=()
    version=$(select_tool_version "$@")
    platform=$(platform_string)
    source "$toolshed_root/metadata/nvm.sh"
    checksum=$(tool_checksum "$version" "$platform") || _installer_fail "No pinned NVM archive for $version/$platform."
    [[ ${git_commit[$version]:-} && ${git_tag[$version]:-} ]] ||
        _installer_fail "No pinned NVM Git metadata for $version/$platform."
    actual=
    if [[ -e $TOOLSHED_NVM_DIR || -L $TOOLSHED_NVM_DIR ]]; then
        [[ -d $TOOLSHED_NVM_DIR && ! -L $TOOLSHED_NVM_DIR && -f $TOOLSHED_NVM_DIR/nvm.sh ]] || _installer_fail "Incomplete or unsupported NVM installation: $TOOLSHED_NVM_DIR"
        actual=$(NVM_DIR="$TOOLSHED_NVM_DIR" bash -c 'source "$NVM_DIR/nvm.sh" --no-use; nvm --version') || _installer_fail 'Cannot read installed NVM version.'
    fi
    if [[ $actual != "$version" ]]; then
        archive="$TOOLSHED_DOWNLOAD_DIR/$platform/nvm/$version/nvm-$version.tar.gz"
        legacy="$TOOLSHED_DOWNLOAD_DIR/nvm/$version/nvm-$version.tar.gz"
        if [[ ! -e $archive && ! -L $archive ]]; then
            migrate_verified_cache "$legacy" "$archive" "$checksum" || true
        fi
        [[ -e $archive || -L $archive ]] || nvm_prepare_archive "$version" "$checksum" "$archive"
        verify_sha256 "$archive" "$checksum"
        mkdir -p -- "$(dirname -- "$TOOLSHED_NVM_DIR")"
        stage_directory staging "$(dirname -- "$TOOLSHED_NVM_DIR")"
        tar -xzf "$archive" -C "$staging" || _installer_fail 'Cannot extract NVM archive.'
        staged_version=$(NVM_DIR="$staging/nvm-$version" bash -c 'source "$NVM_DIR/nvm.sh" --no-use; nvm --version')
        [[ $staged_version == "$version" ]] || _installer_fail 'Unexpected NVM version.'
        if [[ -n $actual ]]; then
            _installer_require python3
            python3 "$_installer_library_dir/replace-nvm.py" "$staging/nvm-$version" "$TOOLSHED_NVM_DIR" "$TOOLSHED_NVM_GIT_DIR"
        else
            [[ ! -e $TOOLSHED_NVM_DIR && ! -L $TOOLSHED_NVM_DIR ]] || _installer_fail 'NVM destination appeared during staging.'
            mv -T -- "$staging/nvm-$version" "$TOOLSHED_NVM_DIR"
        fi
    fi
    printf 'NVM %s is installed in %s\n' "$version" "$TOOLSHED_NVM_DIR"
}
