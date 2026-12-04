#!/usr/bin/env bash
# Unit tests for lib/toolshed.sh (the `toolshed` commands) and the descriptor reader in lib/tool.sh.
set -euo pipefail
source <(knockout.sh fn-suite)
source "$TESTSUITE_DIR/../../lib/install.sh"
source "$TESTSUITE_DIR/../../lib/tool.sh"
source "$TESTSUITE_DIR/../../lib/records.sh"
source "$TESTSUITE_DIR/../../lib/toolshed.sh"
source "$TESTSUITE_DIR/lib/helpers.sh"
repository=$toolshed_root

# A repository from setup_repo plus empty TOOLSHED_* directories under the case directory.
setup_shed() {
    setup_repo
    mkdir -p -- "$case_dir/bin" "$case_dir/opt" "$case_dir/nvm"
    TOOLSHED_BIN_DIR="$case_dir/bin" TOOLSHED_OPT_DIR="$case_dir/opt" TOOLSHED_NVM_DIR="$case_dir/nvm"
    TOOLSHED_EXEC_DIR="$case_dir/exec dir" TOOLSHED_LEGACY_OPT_DIR=
    TOOLSHED_STATE_DIR="$case_dir/state dir"
    platform_string() { echo linux-x64; }
}

# Replace demo's discovery time of VERSION with STAMP.
stamp_demo() {
    sed -i -E "s/^($1\\|[^|]*\\|[^|]*\\|)[^|]*\$/\\1$2/" "$repo/metadata/artifacts/demo.psv"
}

# Write an executable script PATH with BODY. A command in the bin dir is installed as Toolshed does: the file in
# TOOLSHED_EXEC_DIR, linked from the bin dir.
script() {
    local path=$1
    if [[ ${path%/*} == "$case_dir/bin" ]]; then
        path="$TOOLSHED_EXEC_DIR/${1##*/}"
        mkdir -p -- "$case_dir/bin"
        ln -sfn -- "$path" "$1"
    fi
    mkdir -p -- "${path%/*}"
    printf '#!/bin/sh\n%s\n' "$2" > "$path"
    chmod +x -- "$path"
}

# Write a regular executable file PATH (not a link) with BODY, as other installers do.
plain_file() {
    mkdir -p -- "${1%/*}"
    printf '#!/bin/sh\n%s\n' "$2" > "$1"
    chmod +x -- "$1"
}

# TEXT SCHEME EXPECTED (SCHEME - for none): the first version of the scheme that is not part of a longer dotted
# number; semver2 by default, major-minor as printed, jdk-jep322 up to five parts with the short GA form padded.
d_version_in() {
    cat <<'ROWS'
'go version go1.27.4 linux/amd64' - 1.27.4
v24.1.0 - 24.1.0
'build 1.2.3.4, release 5.6.7' - 5.6.7
'none 1.2' - ''
'openjdk 25.0.5.1 2026-11-18 LTS' - ''
'Async-profiler 4.6 built on Oct 12 2026' - ''
'Async-profiler 4.6 built on Oct 12 2026' major-minor 4.6
'Async-profiler 4.2.1 built on Nov 21 2025' major-minor 4.2.1
'openjdk 25.0.5.1 2026-11-18 LTS' jdk-jep322 25.0.5.1
'openjdk 25.0.5 2026-10-20 LTS' jdk-jep322 25.0.5
'openjdk 25 2025-09-16 LTS' jdk-jep322 25.0.0
ROWS
}

t_version_in() {
    echo "# version_in [$1] ${2/#-/semver2}: [$3]"
    local -a scheme=()
    [[ $2 == - ]] || scheme=("$2")
    assert_eq "$(version_in "$1" "${scheme[@]}")" "$3" "$1"
}

t_version_in_follows_the_loaded_tool() {
    echo "# without a scheme argument, version_in reads the loaded tool's version_scheme"
    tool_settings async-profiler
    assert_eq "$(version_in 'Async-profiler 4.6 built on Oct 12 2026')" 4.6 major-minor
    tool_settings java25
    assert_eq "$(version_in 'openjdk 25.0.5.1 2026-11-18 LTS')" 25.0.5.1 jdk-jep322
}

t_version_max_orders_patch_releases() {
    echo "# version_max compares numerically; a patch release is newer than its update"
    tool_settings java25
    assert_eq "$(printf '%s\n' 25.0.5 25.0.5.1 25.0.10 | version_max)" 25.0.10 max
    assert_eq "$(printf '%s\n' 25.0.5 25.0.5.1 | version_max)" 25.0.5.1 'patch is newer'
}

# INSTALLED AVAILABLE EXPECTED: yes when the versions differ in either direction, no, or unknown.
d_version_status() {
    cat <<'ROWS'
1.9.0 1.10.0 yes
1.10.0 1.9.0 yes
2.0.0 2.0.0 no
'?' 2.0.0 unknown
2.0.0 '' unknown
ROWS
}

t_version_status() {
    echo "# update status of [$1] against [$2]: $3"
    assert_eq "$(version_status "$1" "$2")" "$3" status
}

t_tool_settings_reads_without_sourcing() {
    echo "# tool_settings applies defaults and unquotes values, defining no hooks"
    setup_shed
    printf "kind=bin\nversion_args='version --client'\ntool_install() { :; }\n" > "$repo/tools/quoted.sh"
    tool_settings quoted
    assert_eq "${tool[version_args]}|${tool[executable]}|${tool[detect]}|${tool[archive]}" 'version --client|quoted|run|tar.gz' settings
    ! has_hook tool_install || fail 'hook defined'
    ! (tool_settings Bad) 2>/dev/null || fail 'invalid name accepted'
    ! (tool_settings .hidden) 2>/dev/null || fail 'leading dot accepted'
}

t_tool_name_may_contain_a_dot() {
    echo "# a tool named like its command (knockout.sh) reads tools/knockout.sh.sh and installs that command"
    setup_shed
    printf "kind=bin\n" > "$repo/tools/dotted.sh.sh"
    tool_settings dotted.sh
    assert_eq "${tool[name]}|${tool[executable]}" 'dotted.sh|dotted.sh' settings
    assert_eq "$(tool_names | grep dotted)" dotted.sh names
}

t_load_tool_defines_hooks_and_drops_variables() {
    echo "# load_tool sources hooks but leaves no setting variables behind"
    setup_shed
    printf "kind=scripted\nversion_args='version --client'\ntool_install() { :; }\n" > "$repo/tools/hooked.sh"
    load_tool hooked
    has_hook tool_install || fail 'hook missing'
    [[ -z ${version_args+x} && -z ${kind+x} ]] || fail 'setting variables left behind'
    assert_eq "${tool[version_args]}" 'version --client' setting
}

t_complete_versions_need_every_component() {
    echo "# a version counts only with a digest for every component on the platform"
    setup_shed
    cat > "$repo/metadata/artifacts/multi.psv" <<'PSV'
version|artifact|sha256|discovered_at
1.0.0|/linux-x64/archive/zip|aa|2026-01-01T00:00:00Z
1.0.0|host/linux-x64/archive/zip|bb|2026-01-02T00:00:00Z
2.0.0|/linux-x64/archive/zip|aa|2026-02-01T00:00:00Z
3.0.0|/linux-x64/archive/zip|aa|
3.0.0|host/linux-x64/archive/zip||2026-03-01T00:00:00Z
4.0.0|/darwin-x64/archive/zip|aa|2026-04-01T00:00:00Z
4.0.0|host/darwin-x64/archive/zip|bb|2026-04-01T00:00:00Z
PSV
    tool_settings multi
    assert_eq "$(complete_versions linux-x64)" '1.0.0 2026-01-02T00:00:00Z' linux
    assert_eq "$(complete_versions darwin-x64)" '4.0.0 2026-04-01T00:00:00Z' darwin
}

t_default_version_respects_delay_and_current() {
    echo "# the newest complete version known DELAY days ago, the installed one, else the oldest recorded one"
    local now
    now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    setup_shed
    tool_settings demo
    assert_eq "$(default_version 0)" 1.3.0 newest
    assert_eq "$(default_version 8)" 1.2.10 'unstamped 1.3.0 held back'
    stamp_demo 1.2.10 "$now"
    assert_eq "$(default_version 8)" 1.2.9 delayed
    assert_eq "$(default_version 8 1.2.10)" 1.2.10 'installed stays eligible'
    stamp_demo 1.2.9 "$now"
    assert_eq "$(default_version 8)" 1.2.9 'none settled: oldest'
    tool[version_prefix]=1.3.
    assert_eq "$(default_version 8)" 1.3.0 prefix
    tool[version_prefix]=''
    installed[demo]=1.2.10
    assert_eq "$(target_version 8)" 1.2.10 'target keeps the installed version'
    rm -- "$repo/metadata/artifacts/demo.psv"
    assert_eq "$(default_version)" '' 'no records'
}

t_select_tool_version() {
    echo "# the override wins and must be valid; the delay is optional; without records there is no default"
    setup_shed
    tool_settings demo
    assert_eq "$(select_tool_version)" 1.3.0 'default: no delay'
    assert_eq "$(TOOLSHED_DELAY_DAYS=8 select_tool_version)" 1.2.10 'with a delay'
    ! (TOOLSHED_DELAY_DAYS=-1 select_tool_version) 2>/dev/null || fail 'negative delay accepted'
    ! (TOOLSHED_DELAY_DAYS=x select_tool_version) 2>/dev/null || fail 'invalid delay accepted'
    assert_eq "$(TOOLSHED_OVERRIDE_TOOL_VERSION=1.2.9 select_tool_version)" 1.2.9 override
    ! (TOOLSHED_OVERRIDE_TOOL_VERSION=latest select_tool_version) 2>/dev/null || fail 'invalid override accepted'
    tool[selected]=1.2.9
    assert_eq "$(select_tool_version)" 1.2.9 'chosen by install_tool'
    unset 'tool[selected]'
    rm -- "$repo/metadata/artifacts/demo.psv"
    ! (select_tool_version) 2>/dev/null || fail 'default without records'
}

t_recorded_versions_lists_all_platforms() {
    echo "# recorded_versions lists every recorded non-license version, ascending"
    setup_shed
    printf '2.0.0|/license|aa|\n2.1.0|/darwin-x64/archive/tar.gz|aa|\n' >> "$repo/metadata/artifacts/demo.psv"
    tool_settings demo
    assert_eq "$(recorded_versions | paste -sd, -)" 1.2.9,1.2.10,1.3.0,2.1.0 versions
    tool[version_prefix]=1.2.
    assert_eq "$(recorded_versions | paste -sd, -)" 1.2.9,1.2.10 prefix
}

t_recorded_versions_follow_the_scheme() {
    echo "# four-part versions are listed for jdk-jep322 tools only"
    setup_shed
    printf '1.2.10.1|/linux-x64/archive/tar.gz|aa|\n' >> "$repo/metadata/artifacts/demo.psv"
    tool_settings demo
    assert_eq "$(recorded_versions | paste -sd, -)" 1.2.9,1.2.10,1.3.0 semver2
    tool[version_scheme]=jdk-jep322
    assert_eq "$(recorded_versions | paste -sd, -)" 1.2.9,1.2.10,1.2.10.1,1.3.0 jdk-jep322
}

t_detect_run() {
    echo "# run: the version printed by the executable, ? on failure, nothing when absent"
    setup_shed
    printf "kind=bin\nversion_args='version --short'\nversion_env=DEMO_FLAG=on\n" > "$repo/tools/demo.sh"
    tool_settings demo
    assert_eq "$(detect_version)" '' absent
    script "$case_dir/bin/demo" '[ "$1 $2 $DEMO_FLAG" = "version --short on" ] && echo "demo v1.2.3 (abc)"'
    assert_eq "$(detect_version)" 1.2.3 version
    script "$case_dir/bin/demo" 'echo no version'
    assert_eq "$(detect_version)" '?' unreadable
    script "$case_dir/bin/demo" 'echo 1.2.3; exit 1'
    assert_eq "$(detect_version)" '?' failing
}

t_detect_digest() {
    echo "# digest: the recorded version whose binary digest matches the installed bytes"
    setup_shed
    printf 'kind=bin\ndetect=digest\narchive=binary\n' > "$repo/tools/demo.sh"
    script "$case_dir/bin/demo" 'exit 0'
    local digest
    digest=$(sha256sum < "$case_dir/bin/demo")
    printf '1.4.0|/linux-x64/binary|%s|\n2.0.0|/linux-aarch64/binary|%s|\n' "${digest%% *}" "${digest%% *}" \
        >> "$repo/metadata/artifacts/demo.psv"
    tool_settings demo
    assert_eq "$(detect_version)" 1.4.0 match
    platform_string() { echo linux-aarch64; }
    assert_eq "$(detect_version)" 2.0.0 'host platform'
    platform_string() { "$_installer_library_dir/platform.sh"; }
    printf 'changed\n' >> "$case_dir/bin/demo"
    assert_eq "$(detect_version)" '?' modified
}

t_detect_link_and_dirs() {
    echo "# link: the linked package version; dirs: the newest version directory"
    setup_shed
    printf 'kind=opt\ndetect=link\n' > "$repo/tools/demo.sh"
    script "$case_dir/opt/demo/1.0.6/bin/demo" 'exit 0'
    ln -s -- "$case_dir/opt/demo/1.0.6/bin/demo" "$case_dir/bin/demo"
    tool_settings demo
    assert_eq "$(detect_version)" 1.0.6 link
    script "$case_dir/elsewhere/demo" 'exit 0'
    ln -sfn -- "$case_dir/elsewhere/demo" "$case_dir/bin/demo"
    assert_eq "$(detect_version)" '?' foreign
    tool[detect]=dirs
    mkdir -p -- "$case_dir/opt/demo/1.0.10" "$case_dir/opt/demo/latest"
    assert_eq "$(detect_version)" 1.0.10 dirs
    mkdir -p -- "$case_dir/opt/demo/1.0.10.1"
    assert_eq "$(detect_version)" 1.0.10 'dirs ignore four parts for semver2'
    tool[version_scheme]=jdk-jep322
    assert_eq "$(detect_version)" 1.0.10.1 'dirs with jdk-jep322'
    script "$case_dir/opt/demo/1.0.10.1/bin/demo" 'exit 0'
    ln -sfn -- "$case_dir/opt/demo/1.0.10.1/bin/demo" "$case_dir/bin/demo"
    tool[detect]=link
    assert_eq "$(detect_version)" 1.0.10.1 'link with jdk-jep322'
    tool[version_scheme]=semver2
    assert_eq "$(detect_version)" '?' 'link ignores four parts for semver2'
    rm -rf -- "$case_dir/opt/demo" "$case_dir/bin/demo"
    tool[detect]=dirs
    assert_eq "$(detect_version)" '' none
}

t_detect_nvm() {
    echo "# nvm: the sourced nvm's version"
    setup_shed
    printf 'kind=scripted\ndetect=nvm\n' > "$repo/tools/nvm.sh"
    tool_settings nvm
    assert_eq "$(detect_version)" '' absent
    printf 'nvm() { echo 0.41.0; }\n' > "$case_dir/nvm/nvm.sh"
    assert_eq "$(detect_version)" 0.41.0 nvm
}

t_record_install_writes_state_and_log() {
    echo "# record_install replaces installed/NAME atomically and appends to install.log; failures only log"
    local log
    setup_shed
    assert_eq "$(installed_record demo)" '' 'nothing recorded'
    record_install demo 1.2.9 default
    record_install demo 1.2.10 update
    record_install demo 1.3.0 update failed
    assert_eq "$(installed_record demo)" 1.2.10 state
    log=$(cut -d'|' -f2- < "$TOOLSHED_STATE_DIR/install.log")
    assert_eq "$log" 'tool|version|platform|selection|result
demo|1.2.9|linux-x64|default|installed
demo|1.2.10|linux-x64|update|installed
demo|1.3.0|linux-x64|update|failed' log
    [[ $(sed -n 2p "$TOOLSHED_STATE_DIR/install.log") =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z\| ]] || fail 'time'
    assert_eq "$(find "$TOOLSHED_STATE_DIR" -name '.*' | wc -l)" 0 'temporary files'
    record_install multi 2.0.0 override
    assert_eq "$(shed_log demo | wc -l)" 4 'filtered log'
    assert_eq "$(shed_log | tail -n 1 | cut -d'|' -f2-3)" 'multi|2.0.0' 'whole log'
}

t_available_reports_versions() {
    echo "# toolshed available shows the default, installed version and recorded version count, not detect=none tools"
    setup_shed
    printf 'kind=scripted\ndetect=none\n' > "$repo/tools/self.sh"
    rm -- "$repo/tools/multi.sh"
    assert_eq "$(shed_available)" "TOOL  DEFAULT  INSTALLED  VERSIONS
demo  1.3.0    -          3" absent
    script "$case_dir/bin/demo" 'echo 1.2.8'
    assert_eq "$(shed_available)" "TOOL  DEFAULT  INSTALLED  VERSIONS
demo  1.3.0    1.2.8      3" installed
    script "$case_dir/bin/demo" 'echo no version'
    assert_eq "$(TOOLSHED_DELAY_DAYS=8 shed_available)" "TOOL  DEFAULT  INSTALLED  VERSIONS
demo  1.2.10   ?          3" 'unreadable, delayed'
}

t_update_cell_shows_the_version_to_move_to() {
    echo "# UPDATE: - when current or pinned, a newer default, an older one marked, ? when unknown"
    assert_eq "$(update_cell 1.9.0 1.10.0)" 1.10.0 newer
    assert_eq "$(update_cell 1.10.0 1.10.0)" - current
    assert_eq "$(update_cell 1.10.0 1.9.0)" '1.9.0 (older)' older
    assert_eq "$(update_cell '?' 1.9.0)" '?' unknown
    assert_eq "$(update_cell 1.9.0 1.10.0 '1.9.0|version')" - pinned
}

t_installed_table_shows_updates_and_default_lines() {
    echo "# toolshed installed: pinned versions marked, the update, the newest recorded version, default lines"
    setup_shed
    rm -- "$repo/tools/multi.sh"
    printf 'kind=bin\ndefault_links=node\n' > "$repo/tools/line.sh"
    printf 'version|artifact|sha256|discovered_at\n1.0.0|/linux-x64/binary|%s|\n' "$(printf '1%.0s' {1..64})" \
        > "$repo/metadata/artifacts/line.psv"
    script "$case_dir/bin/demo" 'echo 1.2.9'
    script "$case_dir/bin/line" 'echo 1.0.0'
    assert_eq "$(TOOLSHED_DELAY_DAYS=8 shed_installed)" "TOOL  INSTALLED  UPDATE  AVAILABLE  DEFAULT
demo  1.2.9      1.2.10  1.3.0      -
line  1.0.0      -       1.0.0      no" 'not default, delayed'
    mkdir -p -- "$TOOLSHED_STATE_DIR/defaults" "$TOOLSHED_STATE_DIR/pinned"
    printf 'line\n' > "$TOOLSHED_STATE_DIR/defaults/node"
    printf 'line\n' > "$TOOLSHED_STATE_DIR/defaults/npm"
    printf '1.2.9|version\n' > "$TOOLSHED_STATE_DIR/pinned/demo"
    assert_eq "$(shed_installed)" "TOOL  INSTALLED       UPDATE  AVAILABLE  DEFAULT
demo  1.2.9 (pinned)  -       1.3.0      -
line  1.0.0           -       1.0.0      yes (node npm)" 'pinned, default'
}

t_readme_catalog_groups_all_descriptors() {
    echo "# catalog includes unversioned tools, grouped by category with sorted rows"
    setup_shed
    printf '%s\n' 'category=Testing' 'description="Run tests."' 'tags="testing ci"' >> "$repo/tools/demo.sh"
    printf '%s\n' 'category=Build' 'description="Build packages."' 'tags=build' >> "$repo/tools/multi.sh"
    printf '%s\n' 'kind=scripted' 'strategy="Linked from checkout"' 'detect=none' 'category=Testing' 'description="Test builds."' 'tags=testing' > "$repo/tools/self.sh"
    mkdir -p "$repo/profile.d"
    touch "$repo/profile.d/self.sh"
    assert_eq "$(readme_tools_table)" '
### Build

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [multi](tools/multi.sh) | Build packages. | `build` | Verified executable, linked in bin |

### Testing

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [demo](tools/demo.sh) | Run tests. | `testing` `ci` | Verified executable, linked in bin |
| [self](tools/self.sh) | Test builds. | `testing` | Linked from checkout (source [`profile.d/self.sh`](profile.d/self.sh)) |' catalog
}

t_readme_opt_install_schemes() {
    echo "# opt rows reflect configured destinations and links"
    local catalog
    toolshed_root=$repository
    catalog=$(readme_tools_table)
    grep -F '[go](tools/go.sh)' <<< "$catalog" | grep -Fq 'Verified package in opt, entry points linked in bin' || fail 'linked opt'
    grep -F '[java8](tools/java8.sh)' <<< "$catalog" | grep -Fq 'Verified package in opt (source' || fail 'unlinked opt'
    grep -F '[node24](tools/node24.sh)' <<< "$catalog" | grep -Fq 'entry points linked in bin (source' || fail 'profile'
}

# One case per descriptor of the repository.
d_repository_descriptor_is_complete() {
    toolshed_root=$repository tool_names
}

t_repository_descriptor_is_complete() {
    echo "# descriptor $1 parses and carries the settings its kind needs"
    local name=$1 file="$repository/tools/$1.sh" text
    toolshed_root=$repository tool_settings "$name"
    [[ ${tool[description]:-} && ${tool[category]:-} && ${tool[tags]:-} ]] || fail "$name: missing catalog settings"
    text=$(< "$file")
    bash -n "$file" || fail "$name: syntax"
    case ${tool[kind]:-} in
        bin) [[ ${tool[url]:-}${tool[asset]:-} ]] || fail "$name: bin tools need url or asset"
             [[ ${tool[archive]} == binary || ${tool[member]:-} ]] || fail "$name: archived executables need a member" ;;
        opt) [[ ${tool[url]:-}${tool[asset]:-} && ${tool[root]:-} && $text == *'tool_validate()'* ]] || fail "$name: opt needs url or asset, root, tool_validate" ;;
        scripted) [[ $text == *'tool_install()'* && ${tool[strategy]:-} ]] || fail "$name: scripted needs tool_install and strategy" ;;
        *) fail "$name: invalid kind ${tool[kind]:-}" ;;
    esac
    [[ ${tool[archive]} =~ ^(binary|tar\.gz|zip)$ ]] || fail "$name: archive ${tool[archive]}"
    if [[ ${tool[discover]:-} != none && ${tool[kind]} != scripted ]]; then
        [[ ${tool[license]:-} ]] || fail "$name: discoverable tools record a license"
        [[ ${tool[repo]:-} || $text == *'tool_license()'* ]] || fail "$name: no license source"
    fi
}

# One case per versioned descriptor of the repository.
d_repository_tool_has_a_default() {
    toolshed_root=$repository versioned_tool_names
}

t_repository_tool_has_a_default() {
    echo "# $1 has a recorded default version for linux-x64"
    toolshed_root=$repository
    platform_string() { echo linux-x64; }
    tool_settings "$1"
    [[ $(default_version "$(delay_days)") ]] || fail "$1: no recorded default"
}

t_repository_component_alias() {
    echo "# codex-code-mode-host is the host component of codex"
    toolshed_root=$repository
    record_location codex-code-mode-host 1.0.0/linux-x64
    assert_eq "${record_table##*/}|$record_artifact" 'codex.psv|host/linux-x64/archive/tar.gz' alias
}

t_install_guard_replaces_another_version_only_when_forced() {
    echo "# install keeps or repairs the installed version; another one, older, newer or unknown, needs --force-update"
    local status
    setup_shed
    tool_settings demo
    check() { # INSTALLED SELECTED FORCE -> exit status of check_install_allowed
        ( stub_version=$1; detect_version() { printf "%s" "$stub_version"; }
          TOOLSHED_FORCE_UPDATE=$3 check_install_allowed demo "$2" ) 2>/dev/null
    }
    check '' 1.2.10 '' || fail 'fresh install refused'
    check 1.2.10 1.2.10 '' || fail 'repair refused'
    check 1.2.9 1.2.10 '' && fail 'older installation replaced without the flag'
    check 1.2.9 1.2.10 1 || fail 'forced update refused'
    check 1.3.0 1.2.10 '' && fail 'newer installation replaced without the flag'
    check 1.3.0 1.2.10 1 || fail 'forced downgrade refused'
    check '?' 1.2.10 '' && fail 'unknown installation replaced without the flag'
    check '?' 1.2.10 1 || fail 'forced replacement of an unknown installation refused'
    status=0
    ( detect_version() { echo 1.3.0; }; check_install_allowed demo 1.2.10 demo@1.2.10 ) 2> "$case_dir/err" || status=$?
    (( status )) && grep -qF 'demo 1.3.0 is installed; run toolshed install --force-update demo@1.2.10 to replace it with 1.2.10' \
        "$case_dir/err" || fail "message: $(< "$case_dir/err")"
}

t_reference_time_from_as_of_or_release() {
    echo "# defaults are chosen as of --as-of, else a release's VERSION time, else now"
    setup_shed
    assert_eq "$(reference_time)" '' checkout
    printf '2026.11.19.08\n' > "$repo/VERSION"
    assert_eq "$(reference_time)" 2026-11-19T08:00:00Z release
    printf '2026.11.19.08-dirty\n' > "$repo/VERSION"
    assert_eq "$(reference_time)" 2026-11-19T08:00:00Z 'dirty release'
    assert_eq "$(TOOLSHED_AS_OF='2026-11-02 13:00' reference_time)" 2026-11-02T13:00:00Z 'as-of wins'
    (TOOLSHED_AS_OF=garbage reference_time) 2>/dev/null && fail 'invalid time accepted'
    true
}

t_default_version_as_of() {
    echo "# as of T: the delay counts back from T, and versions found after T or without a time do not exist"
    setup_shed
    tool_settings demo
    assert_eq "$(TOOLSHED_AS_OF=2026-11-30 default_version 8)" 1.2.10 'settled by T'
    assert_eq "$(TOOLSHED_AS_OF=2026-11-20 default_version 8)" 1.2.9 '1.2.10 too new at T'
    assert_eq "$(TOOLSHED_AS_OF=2026-11-20 default_version 0)" 1.2.10 'no delay'
    assert_eq "$(TOOLSHED_AS_OF=2026-11-20 default_version 0 1.3.0)" 1.2.10 'unstamped installed version ignored'
    assert_eq "$(TOOLSHED_AS_OF=2026-11-05 default_version 8)" 1.2.9 'none settled: oldest known at T'
    assert_eq "$(TOOLSHED_AS_OF=2026-10-01 default_version 0)" '' 'nothing known at T'
    printf '2026.11.20.00\n' > "$repo/VERSION"
    assert_eq "$(default_version 8)" 1.2.9 'release time'
    local status=0 output
    output=$(TOOLSHED_AS_OF=2026-10-01 select_tool_version 2>&1) || status=$?
    (( status )) && [[ $output == *'as of 2026-10-01T00:00:00Z'* ]] || fail "no version as of T: $output"
}

t_pins_are_recorded_in_state() {
    echo "# record_pin writes VERSION|SELECTION atomically; pinned_record reads it back"
    setup_shed
    assert_eq "$(pinned_record demo)" '' 'not pinned'
    record_pin demo 1.2.9 version
    assert_eq "$(pinned_record demo)" '1.2.9|version' pinned
    record_pin demo 1.2.10 as-of=2026-11-20T00:00:00Z
    assert_eq "$(< "$TOOLSHED_STATE_DIR/pinned/demo")" '1.2.10|as-of=2026-11-20T00:00:00Z' replaced
    [[ -z $(find "$TOOLSHED_STATE_DIR/pinned" -name '.*') ]] || fail 'temporary file left'
}


t_pull_checkout_only_for_git_checkouts_when_online() {
    echo "# pull only a git checkout with an upstream, unless offline; the pull reports on stderr"
    setup_shed
    git() { [[ $3 != rev-parse ]] || return "${upstream_status:-0}"; printf '%s\n' "$*" > "$case_dir/git args"; echo pulled; }
    ! wants_pull "$repo" || fail 'pulls a directory without .git'
    mkdir -- "$repo/.git"
    wants_pull "$repo" || fail 'does not pull a git checkout'
    ! TOOLSHED_OFFLINE=1 wants_pull "$repo" || fail 'pulls when offline'
    ! upstream_status=1 wants_pull "$repo" || fail 'pulls a branch without upstream'
    assert_eq "$(pull_checkout "$repo" 2> /dev/null)" '' 'stdout stays clean'
    assert_eq "$(< "$case_dir/git args")" "-C $repo pull --ff-only" 'git arguments'
    git() { return 1; }
    ! pull_checkout "$repo" 2> "$case_dir/errors" || fail 'pull failure ignored'
    grep -q -- 'git pull failed' "$case_dir/errors" || fail 'failure not reported'
    unset -f git
}

t_version_recorded_needs_a_complete_platform_entry() {
    echo "# a version counts as recorded only when complete for this platform"
    setup_shed
    version_recorded demo 1.2.10 || fail '1.2.10 not recorded'
    ! version_recorded demo 9.9.9 || fail 'unknown version recorded'
    printf 'version|artifact|sha256|discovered_at\n1.0.0|/linux-x64/archive/zip|aa|\n' > "$repo/metadata/artifacts/multi.psv"
    ! version_recorded multi 1.0.0 || fail 'incomplete version recorded'
}

t_shed_run_update_only_named_tools() {
    echo "# toolshed update TOOL... updates only the named installed tools; TOOL@VERSION installs and pins that version"
    setup_shed
    script "$case_dir/bin/demo" 'echo 1.2.9'
    mkdir -p -- "$repo/lib"
    script "$repo/lib/install-tool.sh" "printf '%s|%s|%s\n' \"\$*\" \"\${TOOLSHED_FORCE_UPDATE:-}\" \"\${TOOLSHED_INSTALL_SELECTION:-}\" >> '$case_dir/installs'"
    shed_run update 0 demo@1.2.10 > "$case_dir/out" 2> /dev/null || fail 'explicit version failed'
    assert_eq "$(< "$case_dir/installs")" 'demo@1.2.10|1|' 'explicit selection, forced, not an update'
    grep -q 'demo: installed 1.2.10 (pinned)' "$case_dir/out" || fail "$(< "$case_dir/out")"
    rm -- "$case_dir/installs"
    ! shed_run update 0 multi > "$case_dir/out" 2> "$case_dir/errors" || fail 'uninstalled tool accepted'
    grep -q 'multi: not installed' "$case_dir/errors" || fail "$(< "$case_dir/errors")"
    [[ ! -e $case_dir/installs ]] || fail 'installed an uninstalled tool'
}

t_shed_discoverable_host_filters_platforms() {
    echo "# toolshed discoverable lists tools with a discovery; --host only those built for this host's platform"
    setup_shed
    printf 'kind=scripted\ndiscover=none\n' > "$repo/tools/manual.sh"
    printf "kind=bin\nplatforms='linux-x64 linux-aarch64'\n" > "$repo/tools/both.sh"
    assert_eq "$(shed_discoverable)" "both
demo
multi" all
    assert_eq "$(shed_discoverable host)" "both
demo
multi" x64
    platform_string() { echo linux-aarch64; }
    assert_eq "$(shed_discoverable host)" both aarch64
    assert_eq "$(shed_discoverable)" "both
demo
multi" 'all on aarch64'
}

t_shed_run_discover_all_includes_uninstalled_tools() {
    echo "# toolshed discover checks installed tools; --all every tool with a release discovery, installed or not"
    setup_shed
    printf 'kind=scripted\ndiscover=none\n' > "$repo/tools/manual.sh"
    script "$case_dir/bin/demo" 'echo 1.2.9'
    mkdir -p -- "$repo/lib"
    script "$repo/lib/discover-tool.sh" "echo \"\$1\" >> '$case_dir/discovered'; echo 1.3.0"
    shed_run discover 0 > "$case_dir/out" 2>&1 || fail "$(< "$case_dir/out")"
    assert_eq "$(< "$case_dir/discovered")" demo installed
    rm -- "$case_dir/discovered"
    shed_run discover 0 --all > "$case_dir/out" 2>&1 || fail "$(< "$case_dir/out")"
    assert_eq "$(< "$case_dir/discovered")" "demo
multi" all
    grep -q 'demo: 1.3.0 available and cached (installed 1.2.9)' "$case_dir/out" || fail "$(< "$case_dir/out")"
    grep -q 'multi: 1.3.0 recorded and cached (not installed)' "$case_dir/out" || fail "$(< "$case_dir/out")"
    ! grep -q manual "$case_dir/out" || fail 'discover=none listed'
}

t_shed_run_discover_skips_rate_limited_tools() {
    echo "# a discovery that exits 75 (rate limited) is reported as skipped, not as a failure"
    setup_shed
    script "$case_dir/bin/demo" 'echo 1.2.9'
    mkdir -p -- "$repo/lib"
    script "$repo/lib/discover-tool.sh" 'echo "WARNING: example.com is rate limiting (HTTP 429)" >&2; exit 75'
    shed_run discover 0 > "$case_dir/out" 2> "$case_dir/errors" || fail "failed: $(< "$case_dir/errors")"
    grep -q 'demo: rate limited; skipped' "$case_dir/errors" || fail "$(< "$case_dir/errors")"
    grep -q 'rate limiting (HTTP 429)' "$case_dir/errors" || fail 'warning lost'
}

t_foreign_commands_are_not_toolsheds() {
    echo "# a command linked elsewhere by another installer is foreign: listed as such, skipped by update, refused by install"
    setup_shed
    printf 'kind=opt\n' > "$repo/tools/pkg.sh"
    printf 'version|artifact|sha256|discovered_at\n2.0.0|/linux-x64/archive/tar.gz|%s|\n' "$(printf '2%.0s' {1..64})" \
        > "$repo/metadata/artifacts/pkg.psv"
    script "$case_dir/elsewhere/pkg" 'echo 1.0.0'
    ln -s -- "$case_dir/elsewhere/pkg" "$case_dir/bin/pkg"
    script "$case_dir/opt/demo/1.2.9/demo" 'echo 1.2.9'
    ln -s -- "$case_dir/opt/demo/1.2.9/demo" "$case_dir/bin/demo"
    tool_settings pkg
    assert_eq "$(foreign_command)" "$case_dir/elsewhere/pkg" 'foreign link'
    tool_settings demo
    assert_eq "$(foreign_command)" '' 'link into the package directory'
    rm -- "$case_dir/bin/demo"
    plain_file "$case_dir/bin/demo" 'echo 1.2.9'
    assert_eq "$(foreign_command)" "$case_dir/bin/demo" 'regular file'
    rm -- "$case_dir/bin/demo"
    detect_installed
    assert_eq "${installed[pkg]-none}|${foreign[pkg]}" "none|$case_dir/elsewhere/pkg|1.0.0" 'detected as foreign'
    shed_installed | grep -q "^pkg *- (not Toolshed's: 1.0.0) *- *2.0.0" || fail "$(shed_installed)"
    ! shed_run update 0 pkg > /dev/null 2> "$case_dir/errors" || fail 'update accepted a foreign command'
    grep -q "pkg: .*is not Toolshed's; skipped (toolshed install --force-update pkg replaces it)" "$case_dir/errors" ||
        fail "$(< "$case_dir/errors")"
    tool_settings pkg
    ! (check_install_allowed pkg 2.0.0) 2> "$case_dir/errors" || fail 'install accepted a foreign command'
    grep -q "is not Toolshed's (→ $case_dir/elsewhere/pkg)" "$case_dir/errors" || fail "$(< "$case_dir/errors")"
    (TOOLSHED_FORCE_UPDATE=1 check_install_allowed pkg 2.0.0) || fail '--force-update refused'
}

t_ownership_and_legacy_installs() {
    echo "# links into the exec dir or opt are Toolshed's, links into the old ~/opt older installs, regular files not Toolshed's"
    setup_shed
    TOOLSHED_LEGACY_OPT_DIR="$case_dir/old opt"
    printf 'kind=opt\ndetect=dirs\n' > "$repo/tools/jdk.sh"
    printf 'version|artifact|sha256|discovered_at\n1.0.0|/linux-x64/archive/tar.gz|%s|\n' "$(printf '1%.0s' {1..64})" \
        > "$repo/metadata/artifacts/jdk.psv"
    tool_settings demo
    script "$TOOLSHED_EXEC_DIR/demo" 'echo 1.2.9'
    ln -s -- "$TOOLSHED_EXEC_DIR/demo" "$case_dir/bin/demo"
    assert_eq "$(foreign_command)" '' 'link into the exec dir'
    ! legacy_install || fail 'current layout taken for legacy'
    rm -- "$case_dir/bin/demo"
    plain_file "$case_dir/bin/demo" 'echo 1.2.9'
    assert_eq "$(foreign_command)" "$case_dir/bin/demo" 'a regular file is not Toolshed'"'"'s'
    ! legacy_install || fail 'regular file taken for an older install'
    rm -- "$case_dir/bin/demo"
    script "$TOOLSHED_LEGACY_OPT_DIR/demo/1.2.9/bin/demo" 'echo 1.2.9'
    ln -s -- "$TOOLSHED_LEGACY_OPT_DIR/demo/1.2.9/bin/demo" "$case_dir/bin/demo"
    assert_eq "$(foreign_command)" '' 'link into the old opt'
    legacy_install || fail 'link into the old opt not legacy'
    tool_settings jdk
    mkdir -p -- "$TOOLSHED_LEGACY_OPT_DIR/jdk/1.0.0"
    assert_eq "$(detect_version)" 1.0.0 'dirs found in the old opt'
    legacy_install || fail 'old opt package not legacy'
    mkdir -p -- "$TOOLSHED_OPT_DIR/jdk/1.0.0"
    ! legacy_install || fail 'moved package still legacy'
}

t_prune_keeps_pinned_and_linked_versions() {
    echo "# after an install, other versions of the line go, except a pinned one and one a command still links into"
    setup_shed
    printf 'kind=opt\nversion_prefix=1.\n' > "$repo/tools/line.sh"
    tool_settings line
    local version
    for version in 1.1.0 1.2.0 1.3.0 1.4.0 2.0.0; do mkdir -p -- "$TOOLSHED_OPT_DIR/line/$version/bin"; done
    script "$TOOLSHED_OPT_DIR/line/1.2.0/bin/run" 'true'
    ln -s -- "$TOOLSHED_OPT_DIR/line/1.2.0/bin/run" "$case_dir/bin/run"
    record_pin line 1.3.0 version
    assert_eq "$(TOOLSHED_KEEP_VERSIONS=1 prune_old_versions 1.4.0)" '' 'kept with TOOLSHED_KEEP_VERSIONS'
    assert_eq "$(prune_old_versions 1.4.0)" 'removed old line 1.1.0' removed
    assert_eq "$(cd -- "$TOOLSHED_OPT_DIR/line" && echo *)" '1.2.0 1.3.0 1.4.0 2.0.0' remaining
}

testsuite_main "$@"
