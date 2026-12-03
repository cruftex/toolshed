kind=scripted
category='Developer utilities'
description='Install verified development tools and manage their recorded releases with the toolshed command.'
tags='installation version-management'
strategy='Symlink in bin to toolshed in this checkout'
discover=none
detect=none

tool_install() {
    local target="$toolshed_root/bin/toolshed" link="$TOOLSHED_BIN_DIR/toolshed" old="$TOOLSHED_BIN_DIR/shed"
    (( $# == 0 )) || _installer_fail 'Unexpected installer arguments.'
    [[ -x $target ]] || _installer_fail "Missing executable: $target"
    if [[ -L $link && $(readlink -- "$link") != "$target" ]]; then
        # Another checkout or release: replace its link only when asked to.
        [[ ${TOOLSHED_FORCE_UPDATE:-} == 1 ]] ||
            _installer_fail "$link links to $(readlink -- "$link"); run toolshed install --force-update toolshed to replace it."
    elif [[ -e $link && ! -L $link ]]; then
        _installer_fail "Destination already exists: $link"
    fi
    install_symlink "$target" toolshed
    # The command was called shed before; drop only our own old link, never another shed (a hex editor of that name exists).
    if [[ -L $old && $(readlink -- "$old") == "$toolshed_root/bin/shed" ]]; then
        rm -f -- "$old"
    fi
    printf 'Toolshed command is installed in %s\n' "$TOOLSHED_BIN_DIR"
}
