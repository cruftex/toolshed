kind=scripted
category='Developer utilities'
description='Install verified development tools and manage their recorded releases with the shed command.'
tags='installation version-management'
strategy='Symlink in bin to shed in this checkout'
discover=none
detect=none

tool_install() {
    local target="$toolshed_root/bin/shed"
    (( $# == 0 )) || _installer_fail 'Unexpected installer arguments.'
    [[ -x $target ]] || _installer_fail "Missing executable: $target"
    if [[ -e $TOOLSHED_BIN_DIR/shed || -L $TOOLSHED_BIN_DIR/shed ]]; then
        [[ -L $TOOLSHED_BIN_DIR/shed && $(readlink -- "$TOOLSHED_BIN_DIR/shed") == "$target" ]] ||
            _installer_fail "Destination already exists: $TOOLSHED_BIN_DIR/shed"
    fi
    install_symlink "$target" shed
    printf 'Toolshed command is installed in %s\n' "$TOOLSHED_BIN_DIR"
}
