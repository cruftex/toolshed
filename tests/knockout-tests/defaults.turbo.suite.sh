#!/usr/bin/env bash
# Unit tests for shared commands of several release lines: `default_links` and claim_default_link (lib/tool.sh).
set -euo pipefail
source <(knockout.sh fn-suite)
source "$TESTSUITE_DIR/../../lib/install.sh"
source "$TESTSUITE_DIR/../../lib/tool.sh"
source "$TESTSUITE_DIR/../../lib/toolshed.sh"
source "$TESTSUITE_DIR/lib/helpers.sh"

# setup_repo with two Node-like lines, line16 and line22, that share `node` and `npm`, and a version home of each.
setup_lines() {
    setup_repo
    TOOLSHED_BIN_DIR="$case_dir/bin dir"
    TOOLSHED_EXEC_DIR="$case_dir/exec dir" TOOLSHED_LEGACY_OPT_DIR=
    TOOLSHED_OPT_DIR="$case_dir/opt dir"
    TOOLSHED_STATE_DIR="$case_dir/state dir"
    local line
    for line in 16 22; do
        printf "kind=opt\nversion_prefix=%s.\nlinks=bin/node=line%s\ndefault_links='bin/node bin/npm'\n" "$line" "$line" \
            > "$repo/tools/line$line.sh"
        mkdir -p -- "$TOOLSHED_OPT_DIR/line$line/$line.1.0/bin" "$TOOLSHED_OPT_DIR/line$line/$line.2.0/bin"
    done
}

# Link the entries of LINE's VERSION home as the install flow does; extra arguments are `tool` settings (key=value).
link_line() {
    local line=$1 version=$2 setting
    tool_settings "line$line"
    shift 2
    for setting in "$@"; do tool[${setting%%=*}]=${setting#*=}; done
    link_tool_entries "$TOOLSHED_OPT_DIR/line$line/$version"
}

target_of() {
    readlink -- "$TOOLSHED_BIN_DIR/$1"
}

t_first_line_installed_keeps_the_shared_commands() {
    echo "# the first line installed takes node and npm; a second line gets only its own link and a hint"
    setup_lines
    local output
    output=$(link_line 22 22.1.0)
    assert_eq "$output" '' 'first line output'
    assert_eq "$(target_of node)" "$TOOLSHED_OPT_DIR/line22/22.1.0/bin/node" node
    assert_eq "$(target_of npm)" "$TOOLSHED_OPT_DIR/line22/22.1.0/bin/npm" npm
    assert_eq "$(default_link_owner node)" line22 owner
    output=$(link_line 16 16.1.0)
    assert_eq "$output" 'line16: node, npm kept by line22; run toolshed install --default line16 to switch' hint
    assert_eq "$(target_of node)" "$TOOLSHED_OPT_DIR/line22/22.1.0/bin/node" 'node kept'
    assert_eq "$(target_of line16)" "$TOOLSHED_OPT_DIR/line16/16.1.0/bin/node" 'own link'
}

t_default_moves_the_shared_commands() {
    echo "# --default (tool[take_default]) moves every shared command to the line and records it"
    setup_lines
    link_line 22 22.1.0 > /dev/null
    link_line 16 16.1.0 take_default=1 > /dev/null
    assert_eq "$(target_of node)" "$TOOLSHED_OPT_DIR/line16/16.1.0/bin/node" node
    assert_eq "$(target_of npm)" "$TOOLSHED_OPT_DIR/line16/16.1.0/bin/npm" npm
    assert_eq "$(default_link_owner npm)" line16 owner
    assert_eq "$(default_commands line16)" 'node npm' commands
    assert_eq "$(default_commands line22)" '' 'none left'
}

t_owner_follows_its_own_version_changes() {
    echo "# the owning line updates its shared commands to a new version; another line's update leaves them alone"
    setup_lines
    link_line 16 16.1.0 > /dev/null
    link_line 22 22.1.0 > /dev/null
    link_line 16 16.2.0 > /dev/null
    link_line 22 22.2.0 > /dev/null
    assert_eq "$(target_of node)" "$TOOLSHED_OPT_DIR/line16/16.2.0/bin/node" node
    assert_eq "$(target_of line22)" "$TOOLSHED_OPT_DIR/line22/22.2.0/bin/node" 'own link'
}

t_removed_command_is_claimed_again() {
    echo "# a shared command that no longer exists goes to the next line installed"
    setup_lines
    link_line 16 16.1.0 > /dev/null
    rm -- "$TOOLSHED_BIN_DIR/node" "$TOOLSHED_BIN_DIR/npm"
    link_line 22 22.1.0 > /dev/null
    assert_eq "$(target_of node)" "$TOOLSHED_OPT_DIR/line22/22.1.0/bin/node" node
    assert_eq "$(default_link_owner node)" line22 owner
}

t_foreign_files_are_kept_without_default() {
    echo "# an unrecorded file or a link elsewhere is kept; --default replaces it"
    setup_lines
    mkdir -p -- "$TOOLSHED_BIN_DIR"
    printf 'mine\n' > "$TOOLSHED_BIN_DIR/node"
    ln -s -- /usr/bin/true "$TOOLSHED_BIN_DIR/npm"
    local output
    output=$(link_line 16 16.1.0)
    assert_eq "$output" 'line16: node, npm kept by an existing file; run toolshed install --default line16 to switch' hint
    assert_eq "$(< "$TOOLSHED_BIN_DIR/node")" mine 'file kept'
    assert_eq "$(target_of npm)" /usr/bin/true 'link kept'
    [[ ! -e $TOOLSHED_STATE_DIR/defaults/node ]] || fail 'owner recorded'
    link_line 16 16.1.0 take_default=1 > /dev/null
    assert_eq "$(target_of node)" "$TOOLSHED_OPT_DIR/line16/16.1.0/bin/node" replaced
}

t_links_from_before_recording_are_adopted() {
    echo "# an unrecorded link into another version of the same line is adopted; one into another line is not"
    setup_lines
    mkdir -p -- "$TOOLSHED_BIN_DIR"
    ln -s -- "$TOOLSHED_OPT_DIR/line16/16.1.0/bin/node" "$TOOLSHED_BIN_DIR/node"
    ln -s -- "$TOOLSHED_OPT_DIR/line22/22.1.0/bin/npm" "$TOOLSHED_BIN_DIR/npm"
    link_line 16 16.2.0 > /dev/null
    assert_eq "$(target_of node)" "$TOOLSHED_OPT_DIR/line16/16.2.0/bin/node" adopted
    assert_eq "$(default_link_owner node)" line16 owner
    assert_eq "$(target_of npm)" "$TOOLSHED_OPT_DIR/line22/22.1.0/bin/npm" 'other line kept'
    assert_eq "$(default_link_owner npm)" '' 'no npm owner'
}

t_install_default_only_for_named_tools() {
    echo "# install_options exports --default for the install and leaves the tool names"
    setup_lines
    install_options --default --force-update line16
    assert_eq "${TOOLSHED_INSTALL_DEFAULT:-}" 1 'exported'
    assert_eq "${install_args[*]}" line16 'remaining arguments'
}

t_parse_options_anywhere() {
    echo "# options may follow the tool names, take --NAME=VALUE, and only allowed ones are accepted"
    setup_lines
    install_options line16 --force-update --delay-days=3 line22 --offline
    assert_eq "${install_args[*]}" 'line16 line22' 'tools'
    assert_eq "$TOOLSHED_FORCE_UPDATE|$TOOLSHED_DELAY_DAYS|$TOOLSHED_OFFLINE" '1|3|1' 'options'
    parse_options 'all into-checkout' --all node
    assert_eq "$option_all|${option_args[*]}" '1|node' '--all'
    local status=0
    (options_usage='Usage: x'; parse_options 'offline' --all) 2> "$case_dir/errors" || status=$?
    assert_eq "$status" 2 'disallowed option'
    grep -q 'Unknown option: --all' "$case_dir/errors" || fail "$(< "$case_dir/errors")"
    status=0
    (parse_options 'offline' --offline=yes) 2> /dev/null || status=$?
    assert_eq "$status" 2 'value for a flag'
}

# setup_lines whose lines share every executable of bin/ (like the JDKs) instead of naming them.
setup_glob_lines() {
    setup_lines
    local line command
    for line in 16 22; do
        printf "kind=opt\nversion_prefix=%s.\nlinks=bin/node=line%s\ndefault_links='bin/*'\n" "$line" "$line" \
            > "$repo/tools/line$line.sh"
        for command in node npm npx tool4 tool5 tool6; do
            printf '#!/bin/sh\n' > "$TOOLSHED_OPT_DIR/line$line/$line.1.0/bin/$command"
            chmod +x -- "$TOOLSHED_OPT_DIR/line$line/$line.1.0/bin/$command"
        done
        printf 'not executable\n' > "$TOOLSHED_OPT_DIR/line$line/$line.1.0/bin/README"
    done
}

t_glob_default_links_share_every_executable() {
    echo "# default_links='bin/*' claims each executable of bin/, --default moves them all, a long hint is shortened"
    setup_glob_lines
    link_line 22 22.1.0 > /dev/null
    assert_eq "$(default_commands line22)" 'node npm npx tool4 tool5 tool6' 'claimed'
    [[ ! -e $TOOLSHED_BIN_DIR/README ]] || fail 'non-executable linked'
    assert_eq "$(target_of line22)" "$TOOLSHED_OPT_DIR/line22/22.1.0/bin/node" 'own link'
    assert_eq "$(link_line 16 16.1.0)" \
        'line16: node, npm, npx, tool4, tool5 and 1 more kept by line22; run toolshed install --default line16 to switch' hint
    link_line 16 16.1.0 take_default=1 > /dev/null
    assert_eq "$(default_commands line16)" 'node npm npx tool4 tool5 tool6' 'moved'
    assert_eq "$(target_of tool6)" "$TOOLSHED_OPT_DIR/line16/16.1.0/bin/tool6" tool6
}

t_glob_default_links_adopt_links_from_before_ownership() {
    echo "# links to the line's own home made before ownership was recorded (old java25 installs) are adopted"
    setup_glob_lines
    mkdir -p -- "$TOOLSHED_BIN_DIR"
    ln -s -- "$TOOLSHED_OPT_DIR/line22/22.1.0/bin/node" "$TOOLSHED_BIN_DIR/node"
    ln -s -- "$TOOLSHED_OPT_DIR/line22/22.1.0/bin/tool4" "$TOOLSHED_BIN_DIR/tool4"
    assert_eq "$(link_line 22 22.1.0)" '' 'no hint'
    assert_eq "$(default_commands line22)" 'node npm npx tool4 tool5 tool6' 'adopted'
}

testsuite_main "$@"
