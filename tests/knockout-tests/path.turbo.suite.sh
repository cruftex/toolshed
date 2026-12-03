#!/usr/bin/env bash
# Unit tests for the PATH warning (lib/install.sh) and the root defaults in lib/env.sh.
set -euo pipefail
source <(knockout.sh fn-suite)
source "$TESTSUITE_DIR/../../lib/install.sh"
source "$TESTSUITE_DIR/lib/helpers.sh"
repository=$(cd -- "$TESTSUITE_DIR/../.." && pwd)

# A temporary HOME in $case_dir/home, removed when the test exits.
setup_home() {
    case_dir=$(mktemp -d "${TMPDIR:-/tmp}/toolshed test.XXXXXXXX")
    trap 'rm -rf -- "$case_dir"' EXIT
    mkdir -p -- "$case_dir/home"
}

# Print the command line of the warning for bin dir $1 with HOME $2 and PATH $3.
warning() {
    TOOLSHED_BIN_DIR=$1 HOME=$2 PATH=$3 warn_if_bin_dir_not_on_path 2>&1
}

# Install a `demo` command into $1, paste the advised command twice in a fresh shell, and check it runs demo
# and adds exactly one line to .bashrc.
check_pasted_command() {
    local bin=$1 output command
    mkdir -p -- "$bin"
    printf '#!/bin/sh\necho demo ran\n' > "$bin/demo"
    chmod +x -- "$bin/demo"
    output=$(warning "$bin" "$case_dir/home" /usr/bin:/bin)
    command=$(sed -n 4p <<< "$output")
    [[ $command == 'grep -qxF '* ]] || fail "no command in: $output"
    assert_eq "$(HOME="$case_dir/home" PATH=/usr/bin:/bin bash -c "$command; demo")" 'demo ran' 'first paste'
    assert_eq "$(HOME="$case_dir/home" PATH=/usr/bin:/bin bash -c "$command; demo")" 'demo ran' 'second paste'
    assert_eq "$(wc -l < "$case_dir/home/.bashrc")" 1 '.bashrc lines'
}

t_no_warning_when_bin_dir_is_on_path() {
    echo "# an entry naming the bin dir, also with a trailing slash or through a symlink, means no warning"
    setup_home
    mkdir -p -- "$case_dir/bin dir"
    ln -s -- "$case_dir/bin dir" "$case_dir/link"
    assert_eq "$(warning "$case_dir/bin dir" "$case_dir/home" "/usr/bin:$case_dir/bin dir")" '' exact
    assert_eq "$(warning "$case_dir/bin dir" "$case_dir/home" "$case_dir/bin dir/:/usr/bin")" '' 'trailing slash'
    assert_eq "$(warning "$case_dir/bin dir" "$case_dir/home" "$case_dir/link")" '' symlink
}

t_warning_offers_home_relative_command() {
    echo "# a bin dir under HOME is written relative to \$HOME in the advised .bashrc line"
    setup_home
    local output
    output=$(warning "$case_dir/home/.local/bin" "$case_dir/home" /usr/bin)
    assert_eq "$output" "Warning: $case_dir/home/.local/bin is not on your PATH, so the installed commands will not be found.
Paste this into your shell to add it to ~/.bashrc and use it right away:

grep -qxF 'export PATH=\"\$HOME/.local/bin:\$PATH\"' ~/.bashrc 2>/dev/null || printf '%s\n' 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.bashrc; export PATH=\"\$HOME/.local/bin:\$PATH\"; hash -r" warning
}

t_warning_with_empty_path_and_absolute_dir() {
    echo "# an empty PATH warns; a bin dir outside HOME is written as an absolute path"
    setup_home
    local output
    output=$(warning /srv/tools/bin "$case_dir/home" '')
    [[ $output == *'/srv/tools/bin is not on your PATH'* && $output == *'export PATH="/srv/tools/bin:$PATH"'* ]] ||
        fail "unexpected warning: $output"
}

t_pasted_command_works_and_is_idempotent() {
    echo "# the advised command puts the bin dir on PATH now and adds the .bashrc line once"
    setup_home
    check_pasted_command "$case_dir/home/.local/bin"
}

t_pasted_command_quotes_spaces_and_single_quotes() {
    echo "# bin dirs with spaces and single quotes still paste correctly"
    setup_home
    check_pasted_command "$case_dir/home/it's a bin"
    rm -f -- "$case_dir/home/.bashrc"
    check_pasted_command "$case_dir/outside it's a bin"
}

t_no_command_for_unsafe_bin_dir() {
    echo "# characters special inside double quotes leave only the warning, never a broken command"
    setup_home
    local output
    output=$(warning "$case_dir/a\$b" "$case_dir/home" /usr/bin)
    assert_eq "$output" "Warning: $case_dir/a\$b is not on your PATH, so the installed commands will not be found." warning
}

t_root_defaults_are_system_wide() {
    echo "# as root, env defaults to /usr/local/bin, /usr/local/toolshed, /var/lib and /var/cache; exported values still win"
    setup_home
    unshare -r true 2>/dev/null || { echo '# SKIP: unshare -r is not available'; return 0; }
    local output
    output=$(HOME="$case_dir/home" unshare -r bash -c 'source "$1/lib/env.sh"
        printf "%s\n" "$TOOLSHED_BIN_DIR" "$TOOLSHED_EXEC_DIR" "$TOOLSHED_OPT_DIR" "$TOOLSHED_LEGACY_OPT_DIR" \
            "$TOOLSHED_STATE_DIR" "$TOOLSHED_DOWNLOAD_DIR"' _ "$repository")
    assert_eq "$output" '/usr/local/bin
/usr/local/toolshed/bin
/usr/local/toolshed/opt
/opt
/var/lib/toolshed
/var/cache/toolshed/downloads' 'root defaults'
    output=$(HOME="$case_dir/home" TOOLSHED_BIN_DIR="$case_dir/bin" unshare -r bash -c 'source "$1/lib/env.sh"
        printf "%s\n" "$TOOLSHED_BIN_DIR" "$TOOLSHED_NVM_DIR"' _ "$repository")
    assert_eq "$output" "$case_dir/bin
$case_dir/home/.nvm" 'root overrides'
}

t_user_defaults_are_under_home() {
    echo "# as a normal user, env defaults stay under HOME"
    setup_home
    (( EUID != 0 )) || { echo '# SKIP: running as root'; return 0; }
    assert_eq "$(HOME="$case_dir/home" bash -c 'source "$1/lib/env.sh"
        printf "%s\n" "$TOOLSHED_BIN_DIR" "$TOOLSHED_EXEC_DIR" "$TOOLSHED_OPT_DIR" "$TOOLSHED_LEGACY_OPT_DIR"' _ \
        "$repository")" "$case_dir/home/.local/bin
$case_dir/home/.toolshed/bin
$case_dir/home/.toolshed/opt
$case_dir/home/opt" 'user defaults'
    assert_eq "$(HOME="$case_dir/home" TOOLSHED_OPT_DIR="$case_dir/home/opt" bash -c 'source "$1/lib/env.sh"
        printf "[%s]\n" "$TOOLSHED_LEGACY_OPT_DIR"' _ "$repository")" '[]' 'no legacy when packages stay in ~/opt'
}

testsuite_main "$@"
