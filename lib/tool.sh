#!/usr/bin/env bash
# Tool descriptors (tools/<tool>.sh) and the generic install flows. Source after lib/install.sh.

toolshed_root=$(cd -- "$_installer_library_dir/.." && pwd)
declare -gA tool=()
declare -ga tool_keys=()

# Read the top-level KEY=VALUE settings of descriptor FILE into associative array ARRAY, one level of quotes
# removed, without sourcing the file or starting a subshell.
descriptor_read() {
    local -n _descriptor=$2
    local _line _value
    while IFS= read -r _line; do
        [[ $_line =~ ^([a-z_][a-z0-9_]*)=(.*)$ ]] || continue
        _value=${BASH_REMATCH[2]}
        _value=${_value#[\'\"]}
        _descriptor[${BASH_REMATCH[1]}]=${_value%[\'\"]}
    done < "$1"
}

# Print KEY's value from descriptor FILE (the `tool` array stays intact), or DEFAULT.
descriptor_value() {
    local -A _values=()
    descriptor_read "$1" _values
    printf '%s\n' "${_values[$2]-$3}"
}

# Fill the `tool` array with NAME's settings and defaults without sourcing the descriptor (no hooks are defined);
# `tool_keys` lists the keys the descriptor sets.
tool_settings() {
    local name=$1 key
    local -A settings=()
    [[ $name =~ ^[a-z0-9][a-z0-9.-]*$ ]] || _installer_fail "Invalid tool name: $name"
    [[ -f $toolshed_root/tools/$name.sh ]] || _installer_fail "Unknown tool: $name"
    descriptor_read "$toolshed_root/tools/$name.sh" settings
    tool=([name]=$name [executable]=$name [archive]=tar.gz [license_file]=LICENSE
          [platforms]=linux-x64 [version_args]=--version [version_match]='*{version}*' [detect]=run
          [version_scheme]=semver2)
    tool_keys=("${!settings[@]}")
    for key in "${tool_keys[@]}"; do
        tool[$key]=${settings[$key]}
    done
}

# Load NAME's settings into `tool` and source tools/NAME.sh for its hooks, dropping the variables its settings define.
load_tool() {
    local _tool_key
    tool_settings "$1"
    source "$toolshed_root/tools/$1.sh"
    for _tool_key in "${tool_keys[@]}"; do
        unset "$_tool_key"
    done
}

has_hook() {
    declare -F "$1" >/dev/null
}

# Expand {asset} {version} {platform} {repo} {tag} {name} {build} {opt} {nvm} in a descriptor template.
tool_expand() {
    local value=$1 version=$2 platform=${3:-} mapped pair
    local -a pairs=()
    mapped=$platform
    read -ra pairs <<< "${tool[platform_names]:-}"
    for pair in "${pairs[@]}"; do
        [[ ${pair%%=*} != "$platform" ]] || mapped=${pair#*=}
    done
    value=${value//\{asset\}/${tool[asset]:-}}
    value=${value//\{version\}/$version}
    value=${value//\{platform\}/$mapped}
    value=${value//\{repo\}/${tool[repo]:-}}
    value=${value//\{tag\}/${tool[tag]:-}}
    value=${value//\{name\}/${tool[name]}}
    value=${value//\{build\}/${build:-}}
    value=${value//\{opt\}/$TOOLSHED_OPT_DIR}
    value=${value//\{nvm\}/${TOOLSHED_NVM_DIR:-}}
    printf '%s' "$value"
}

# The artifact ID of VERSION on PLATFORM, optionally for a COMPONENT of the tool.
tool_artifact() {
    local platform=$1 component=${2:-}
    if [[ ${tool[archive]} == binary ]]; then printf '%s\n' "$component/$platform/binary"
    else printf '%s\n' "$component/$platform/archive/${tool[archive]}"; fi
}

# The download URL of VERSION on PLATFORM: the URL recorded in the artifact table, else the expanded `url` template.
# With url=recorded the table must provide it.
tool_url() {
    local version=$1 platform=$2 recorded default='https://github.com/{repo}/releases/download/{tag}{version}/{asset}'
    recorded=$(artifact_url "${tool[name]}" "$version" "$(tool_artifact "$platform")") || return 1
    if [[ $recorded ]]; then
        printf '%s' "$recorded"
    elif [[ ${tool[url]:-} == recorded ]]; then
        _installer_fail "No recorded URL for ${tool[name]} $version/$platform."
    else
        tool_expand "${tool[url]:-$default}" "$version" "$platform"
    fi
}

# The recorded artifact for VERSION on PLATFORM, optionally for a COMPONENT of the tool.
tool_checksum() {
    artifact_checksum "${tool[name]}" "$1" "$(tool_artifact "$2" "${3:-}")"
}

# The download cache path of URL for VERSION (on PLATFORM, default the host): `cache_path`, with cache=versioned (a
# publisher that serves every build at the same URL) inside a VERSION directory, so each version keeps its own file.
tool_cache_path() {
    local url=$1 version=$2 platform=${3:-} path
    path=$(cache_path "$url" "$platform") || return 1
    if [[ ${tool[cache]:-} == versioned ]]; then
        version_valid "$version" || _installer_fail "Invalid ${tool[name]} version: $version"
        path="${path%/*}/$version/${path##*/}"
    fi
    printf '%s\n' "$path"
}

# Set the variable named ROOT_VARIABLE to the package root inside extracted DIRECTORY: the expanded `root`
# setting, root='.' for an archive whose files sit at its top level, or with root='*' the archive's single
# top-level directory.
tool_root() {
    local _directory=$1 _version=$2 _platform=$3
    local -n _tool_root=$4
    local -a _entries=()
    if [[ ${tool[root]:-} == '*' ]]; then
        mapfile -t _entries < <(find "$_directory" -mindepth 1 -maxdepth 1 -printf '%f\n')
        (( ${#_entries[@]} == 1 )) && [[ -d $_directory/${_entries[0]} && ! -L $_directory/${_entries[0]} ]] ||
            _installer_fail "Expected one top-level directory in the ${tool[name]} archive."
        _tool_root=${_entries[0]}
    else
        _tool_root=$(tool_expand "${tool[root]}" "$_version" "$_platform")
    fi
    [[ -d $_directory/$_tool_root ]] || _installer_fail "Missing $_tool_root in ${tool[name]} archive."
}

# Print the highest of the versions on stdin (one per line), or nothing.
version_max() {
    sort -V | tail -n 1
}

# Print "VERSION NEWEST_DISCOVERED_AT" for each version of the loaded tool that has a digest for every component
# on PLATFORM; the time is empty when a row has none.
complete_versions() {
    local rows
    rows=$(artifact_rows "${tool[name]}") || return
    [[ $rows ]] || return 0
    awk -F'|' -v platform="$1" -v prefix="${tool[version_prefix]:-}" -v components="${tool[components]:-}" '
        BEGIN { required[""]; n = split(components, pairs, " ")
                for (i = 1; i <= n; i++) { split(pairs[i], pair, "="); required[pair[1]] } }
        $3 != "" && index($1, prefix) == 1 {
            split($2, parts, "/")
            if (parts[2] != platform) next
            have[$1, parts[1]]; versions[$1]
            if ($4 == "") missing[$1]; else if ($4 > newest[$1]) newest[$1] = $4
        }
        END { for (v in versions) { complete = 1
                  for (c in required) if (!((v, c) in have)) complete = 0
                  if (complete) print v, (v in missing ? "" : newest[v]) } }' <<< "$rows"
}

# Print TIME (anything GNU date accepts, read as UTC) as YYYY-MM-DDTHH:MM:SSZ; fail when it is not a time.
normalize_time() {
    TZ=UTC date -u -d "$1" +%Y-%m-%dT%H:%M:%SZ 2> /dev/null || _installer_fail "Invalid time: $1"
}

# Print the time defaults are chosen as of: TOOLSHED_AS_OF (`--as-of`), else a release's commit time from its VERSION
# (YYYY.MM.DD.HH, so an old release always selects the same versions); nothing in a checkout, which means now.
reference_time() {
    local version
    if [[ ${TOOLSHED_AS_OF:-} ]]; then
        normalize_time "$TOOLSHED_AS_OF"
    elif [[ -f $toolshed_root/VERSION ]] && read -r version < "$toolshed_root/VERSION" &&
            [[ $version =~ ^([0-9]{4})\.([0-9]{2})\.([0-9]{2})\.([0-9]{2})(-dirty)?$ ]]; then
        printf '%s-%s-%sT%s:00:00Z\n' "${BASH_REMATCH[@]:1:4}"
    fi
}

# Print the default version of the loaded tool on this platform: the newest complete recorded version discovered at
# least DELAY_DAYS before the reference time (`reference_time`, else now), where CURRENT (the installed version) always
# qualifies. When none qualifies, the oldest complete recorded version; nothing when there is none. With a reference
# time, versions not discovered by then (or without a discovery time) do not count at all.
default_version() {
    local delay=${1:-0} current=${2:-} platform version stamp cutoff reference
    local -a all=() eligible=()
    platform=$(platform_string 2> /dev/null) || return 0
    reference=$(reference_time) || return 1
    if [[ $reference ]]; then
        cutoff=$(date -u -d "@$(( $(date -u -d "$reference" +%s) - delay * 86400 ))" +%Y-%m-%dT%H:%M:%SZ)
    else
        cutoff=$(date -u -d "-$delay days" +%Y-%m-%dT%H:%M:%SZ)
    fi
    while read -r version stamp; do
        version_valid "$version" || continue
        [[ -z $reference ]] || [[ $stamp && ! $stamp > $reference ]] || continue
        all+=("$version")
        if { [[ -z $reference ]] && (( delay == 0 )); } || [[ $version == "$current" ]] ||
                [[ $stamp && ! $stamp > $cutoff ]]; then
            eligible+=("$version")
        fi
    done < <(complete_versions "$platform")
    if (( ${#eligible[@]} )); then printf '%s\n' "${eligible[@]}" | version_max
    elif (( ${#all[@]} )); then printf '%s\n' "${all[@]}" | sort -V | head -n 1; fi
}

# Print the days a recorded release must have been known before it becomes the default: TOOLSHED_DELAY_DAYS
# (`--delay-days`, or set in `lib/env.sh`), 0 when unset.
delay_days() {
    local days=${TOOLSHED_DELAY_DAYS:-0}
    [[ $days =~ ^[0-9]+$ ]] || _installer_fail 'The delay (--delay-days, TOOLSHED_DELAY_DAYS) must be a non-negative integer.'
    printf '%s\n' "$((10#$days))"
}

# Print the version to install: TOOLSHED_OVERRIDE_TOOL_VERSION, else the recorded default (`default_version`).
select_tool_version() {
    local version delay
    (( $# == 0 )) || _installer_fail 'Unexpected installer arguments.'
    if [[ ${tool[selected]:-} ]]; then # Already chosen by install_tool.
        printf '%s\n' "${tool[selected]}"
        return
    fi
    if [[ ${TOOLSHED_OVERRIDE_TOOL_VERSION+x} ]]; then
        version_valid "$TOOLSHED_OVERRIDE_TOOL_VERSION" || _installer_fail 'Invalid TOOLSHED_OVERRIDE_TOOL_VERSION.'
        version=$TOOLSHED_OVERRIDE_TOOL_VERSION
    else
        delay=$(delay_days) || exit
        version=$(default_version "$delay")
        [[ $version ]] || _installer_fail "No recorded ${tool[name]} version for $(platform_string)$(
            reference=$(reference_time) && [[ $reference ]] && printf ' as of %s' "$reference")."
    fi
    [[ -z ${tool[version_prefix]:-} || $version == "${tool[version_prefix]}"* ]] ||
        _installer_fail "Invalid ${tool[name]} version: $version"
    printf '%s\n' "$version"
}

# Print the version recorded as installed for tool NAME in TOOLSHED_STATE_DIR, or nothing.
installed_record() {
    local path="${TOOLSHED_STATE_DIR:-}/installed/$1" version=''
    [[ -n ${TOOLSHED_STATE_DIR:-} && -f $path ]] || return 0
    read -r version < "$path" || true
    printf '%s\n' "$version"
}

# Print the pin of tool NAME in TOOLSHED_STATE_DIR as VERSION|SELECTION, or nothing when it is not pinned.
pinned_record() {
    local path="${TOOLSHED_STATE_DIR:-}/pinned/$1" line=''
    [[ -n ${TOOLSHED_STATE_DIR:-} && -f $path ]] || return 0
    read -r line < "$path" || true
    printf '%s\n' "$line"
}

# Pin tool NAME to VERSION, chosen by SELECTION, so `toolshed update` leaves it alone; replaces the pin atomically.
record_pin() {
    local name=$1 version=$2 selection=$3 state=${TOOLSHED_STATE_DIR:?} temporary
    mkdir -p -- "$state/pinned" || return
    temporary=$(mktemp "$state/pinned/.$name.XXXXXXXX") || return
    _installer_temp_dirs+=("$temporary")
    printf '%s|%s\n' "$version" "$selection" > "$temporary" && mv -f -- "$temporary" "$state/pinned/$name"
}

# Log an installation of NAME VERSION in TOOLSHED_STATE_DIR/install.log as `time|tool|version|platform|selection|result`;
# a successful one also atomically replaces TOOLSHED_STATE_DIR/installed/NAME. SELECTION says why the version was
# chosen: default, version (TOOL@VERSION), override (TOOLSHED_OVERRIDE_TOOL_VERSION), as-of=TIME, update, dependency
# (installed by another tool's install) or detected (an installation from before these records, adopted by
# `toolshed update`); RESULT is installed or failed.
record_install() {
    local name=$1 version=$2 selection=$3 result=${4:-installed} state=${TOOLSHED_STATE_DIR:?} platform temporary
    platform=$(platform_string 2> /dev/null) || platform=unknown
    mkdir -p -- "$state/installed" || return
    if [[ $result == installed ]]; then
        temporary=$(mktemp "$state/installed/.$name.XXXXXXXX") || return
        _installer_temp_dirs+=("$temporary")
        printf '%s\n' "$version" > "$temporary" && mv -f -- "$temporary" "$state/installed/$name" || return
    fi
    [[ -s $state/install.log ]] || printf 'time|tool|version|platform|selection|result\n' >> "$state/install.log"
    printf '%s|%s|%s|%s|%s|%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$name" "$version" "$platform" "$selection" \
        "$result" >> "$state/install.log"
}

# Run the tool's validation hook, or check the output of its version command against version_match.
validate_tool() {
    local target=$1 version=$2 output pattern
    local -a args=() vars=()
    if has_hook tool_validate; then
        tool_validate "$target" "$version" || _installer_fail "${tool[name]} $version validation failed."
        return
    fi
    read -ra args <<< "${tool[version_args]}"
    read -ra vars <<< "${tool[version_env]:-}"
    output=$(env "${vars[@]}" "$target" "${args[@]}" 2>&1) || _installer_fail "Cannot run ${tool[name]}."
    pattern=$(tool_expand "${tool[version_match]}" "$version")
    # shellcheck disable=SC2053
    [[ $output == $pattern ]] || _installer_fail "Unexpected ${tool[name]} version: $output"
}

# Extract the loaded tool's verified package ARCHIVE of VERSION for PLATFORM into DIRECTORY: a zip with archive=zip,
# with archive=binary the download itself as the file `member` (a package of one file, such as a shared library),
# else a gzip tar.
extract_package() {
    local member
    if [[ ${tool[archive]:-} == binary ]]; then
        member=$(tool_expand "${tool[member]:?Missing member for ${tool[name]}}" "${3:-}" "${4:-}")
        [[ $member =~ ^[A-Za-z0-9._+-]+$ && $member != . && $member != .. ]] ||
            _installer_fail "Invalid ${tool[name]} member: $member"
        _installer_require install
        install -m 0644 -- "$1" "$2/$member" || _installer_fail "Cannot stage ${tool[name]} $member."
    elif [[ ${tool[archive]:-} == zip ]]; then
        _installer_require unzip
        unzip -q -- "$1" -d "$2" || _installer_fail "Cannot extract ${tool[name]} archive."
    else
        _installer_require tar
        tar -xzf "$1" -C "$2" || _installer_fail "Cannot extract ${tool[name]} archive."
    fi
}

# Stage the executable from a verified download in OUTPUT_VARIABLE; call directly, not in a subshell.
stage_tool_executable() {
    local _tool_archive=$1 _tool_member=$2
    local -n _tool_output=$3
    case ${tool[archive]} in
        binary) stage_executable "$_tool_archive" _tool_output ;;
        zip) extract_zip_member "$_tool_archive" "$_tool_member" _tool_output ;;
        tar.gz) extract_tar_member "$_tool_archive" "$_tool_member" _tool_output ;;
        *) _installer_fail "Unsupported archive type: ${tool[archive]}" ;;
    esac
}

# Link entries TARGET[=NAME] of `links` into TOOLSHED_BIN_DIR, then claim the `default_links` entries
# (claim_default_link); targets are relative to BASE, globs pick executables. Names another line keeps are reported once.
link_tool_entries() {
    local base=$1 setting entry target name path owner='' shown
    local -a entries=() held=() targets=()
    for setting in links default_links; do
        read -ra entries <<< "${tool[$setting]:-}"
        for entry in "${entries[@]}"; do
            targets=("${entry%%=*}")
            if [[ ${targets[0]} == *'*'* ]]; then # a glob: every executable it matches, under its own name
                targets=()
                for path in "${base:+$base/}"${entry%%=*}; do
                    if [[ -f $path && -x $path ]]; then targets+=("${path#"${base:+$base/}"}"); fi
                done
            fi
            for target in "${targets[@]}"; do
                name=${target##*/}
                [[ $entry != *=* ]] || name=${entry#*=}
                if [[ $setting == links ]]; then
                    install_symlink "${base:+$base/}$target" "$name"
                elif ! claim_default_link "${base:+$base/}$target" "$name" "$base"; then
                    held+=("$name")
                    [[ $owner ]] || owner=$(default_link_owner "$name")
                fi
            done
        done
    done
    (( ${#held[@]} )) || return 0
    shown=$(IFS=,; printf '%s' "${held[*]:0:5}" | sed 's/,/, /g')
    (( ${#held[@]} <= 5 )) || shown+=" and $(( ${#held[@]} - 5 )) more"
    printf '%s: %s kept by %s; run toolshed install --default %s to switch\n' \
        "${tool[name]}" "$shown" "${owner:-an existing file}" "${tool[name]}"
}

# Print the tool recorded in TOOLSHED_STATE_DIR as owning the default command NAME, or nothing.
default_link_owner() {
    local path="${TOOLSHED_STATE_DIR:-}/defaults/$1" owner=''
    [[ -n ${TOOLSHED_STATE_DIR:-} && -f $path ]] || return 0
    read -r owner < "$path" || true
    printf '%s\n' "$owner"
}

# Record the loaded tool as the owner of the default command NAME; replaces the record atomically.
record_default_owner() {
    local name=$1 state=${TOOLSHED_STATE_DIR:?} temporary
    mkdir -p -- "$state/defaults" || return
    temporary=$(mktemp "$state/defaults/.$name.XXXXXXXX") || return
    _installer_temp_dirs+=("$temporary")
    printf '%s\n' "${tool[name]}" > "$temporary" && mv -f -- "$temporary" "$state/defaults/$name"
}

# Succeed when the existing link value CURRENT is one the loaded tool installed before its ownership was recorded:
# TARGET itself, or the same entry in another version home next to BASE of this tool's line (version_prefix).
default_link_adoptable() {
    local current=$1 target=$2 base=$3 parent version legacy=${TOOLSHED_LEGACY_OPT_DIR:-}
    [[ $current == "$target" ]] && return 0
    [[ $base ]] || return 1
    parent=${base%/*}
    # Also a version home where an older Toolshed put packages (TOOLSHED_LEGACY_OPT_DIR).
    [[ -z $legacy || $parent != "$TOOLSHED_OPT_DIR"/* || $current != "$legacy/${parent#"$TOOLSHED_OPT_DIR"/}"/* ]] ||
        parent="$legacy/${parent#"$TOOLSHED_OPT_DIR"/}"
    [[ $current == "$parent"/*/"${target#"$base"/}" ]] || return 1
    version=${current#"$parent"/}
    version=${version%%/*}
    version_valid "$version" && [[ $version == "${tool[version_prefix]:-}"* ]]
}

# Link TARGET as the shared command NAME (for example `node` of node16 and node22) when the loaded tool is its default
# line: when nothing is at NAME yet (the first line installed becomes the default), when the tool already owns NAME,
# when it is adoptable (default_link_adoptable) or with `toolshed install --default` (tool[take_default]). Record the
# owner in TOOLSHED_STATE_DIR/defaults/NAME. Fail, changing nothing, when another tool or an unknown file keeps NAME.
claim_default_link() {
    local target=$1 name=$2 base=${3:-} path="$TOOLSHED_BIN_DIR/$2" owner current
    owner=$(default_link_owner "$name")
    if [[ ${tool[take_default]:-} != 1 && $owner != "${tool[name]}" ]] && [[ -e $path || -L $path ]]; then
        [[ -z $owner && -L $path ]] || return 1
        current=$(readlink -- "$path") && default_link_adoptable "$current" "$target" "$base" || return 1
    fi
    install_symlink "$target" "$name"
    [[ $owner == "${tool[name]}" ]] || record_default_owner "$name" ||
        _installer_fail "Cannot record ${tool[name]} as the default $name."
}

# Print the short license name recorded for VERSION of the loaded tool. Releases ship only the names, so the text's
# path is given when it exists (a checkout or the local metadata), its SHA-256 otherwise.
print_tool_license() {
    local digest file name
    digest=$(artifact_checksum "${tool[name]}" "$1" "${tool[component]:-}/license" 2>/dev/null) || return 0
    file=$(license_file "$digest" name.txt) || return 0
    name=$(< "$file")
    if file=$(license_file "$digest" txt); then
        [[ $file != "$(checkout_metadata_dir)/license/$digest.txt" ]] || file=metadata/license/$digest.txt
        printf 'License: %s (%s)\n' "$name" "$file"
    else
        printf 'License: %s (sha256 %s)\n' "$name" "$digest"
    fi
}

# Fail unless installing VERSION of the loaded tool NAME keeps or repairs what is installed: a different installed
# version (older, newer or unknown), or the command of another installer (foreign_command, lib/toolshed.sh), is
# replaced only with TOOLSHED_FORCE_UPDATE=1 (`toolshed install --force-update`; `toolshed update` skips foreign
# commands). REQUEST is what the user asked for, for the hint. Needs detect_version (lib/toolshed.sh).
check_install_allowed() {
    local name=$1 version=$2 request=${3:-$1} current foreign target=''
    foreign=$(foreign_command)
    [[ -z $foreign || $foreign == "$TOOLSHED_BIN_DIR/${tool[executable]}" ]] || target=" (→ $foreign)"
    [[ -z $foreign || ${TOOLSHED_FORCE_UPDATE:-} == 1 ]] || _installer_fail "$TOOLSHED_BIN_DIR/${tool[executable]} is not\
 Toolshed's$target; remove it, or run toolshed install --force-update $request to replace it."
    current=$(detect_version)
    tool[installed]=$current
    [[ -n $current && $current != "$version" && ${TOOLSHED_FORCE_UPDATE:-} != 1 ]] || return 0
    [[ $current != '?' ]] || current='of unknown version'
    _installer_fail "$name $current is installed; run toolshed install --force-update $request to replace it with $version."
}

# Read the options in ALLOWED (space-separated names without dashes) from ARGS, anywhere among them, and leave the
# other words in `option_args`. Options go into the environment, so commands and installs started from here see
# them: --force-update, --default, --as-of TIME, --delay-days DAYS (also --NAME=VALUE), --offline
# (TOOLSHED_OFFLINE), --into-checkout (TOOLSHED_METADATA_DIR), --all (`option_all`), --verify (`option_verify`) and
# --host (`option_host`). An unknown or disallowed option prints `options_usage` and exits 2.
parse_options() {
    local allowed=" $1 " word name value
    shift
    option_args=()
    option_all=
    option_verify=
    option_host=
    while (( $# )); do
        word=$1
        shift
        if [[ $word != --?* ]]; then
            option_args+=("$word")
            continue
        fi
        name=${word#--}
        name=${name%%=*}
        if [[ $allowed != *" $name "* ]]; then
            printf 'Unknown option: %s\n%s\n' "$word" "${options_usage:-}" >&2
            exit 2
        fi
        case $name in
            as-of|delay-days)
                if [[ $word == *=* ]]; then value=${word#*=}
                else
                    (( $# )) || _installer_fail "--$name needs a value."
                    value=$1
                    shift
                fi ;;
            *) [[ $word != *=* ]] || { printf 'Option --%s takes no value\n%s\n' "$name" "${options_usage:-}" >&2; exit 2; } ;;
        esac
        case $name in
            force-update) export TOOLSHED_FORCE_UPDATE=1 ;;
            default) export TOOLSHED_INSTALL_DEFAULT=1 ;;
            as-of) TOOLSHED_AS_OF=$(normalize_time "$value") || exit; export TOOLSHED_AS_OF ;;
            delay-days) export TOOLSHED_DELAY_DAYS=$value; delay_days > /dev/null ;;
            offline) export TOOLSHED_OFFLINE=1 ;;
            into-checkout) export TOOLSHED_METADATA_DIR=$toolshed_root/metadata ;;
            all) option_all=1 ;;
            verify) option_verify=1 ;;
            host) option_host=1 ;;
        esac
    done
}

# Read the install options (--force-update, --default, --as-of TIME, --delay-days DAYS, --offline, a no-op since
# installs never pull) and leave the tools in `install_args`. `--default` only acts on the tools named, not on their
# dependencies (install_tool).
install_options() {
    parse_options 'force-update default as-of delay-days offline' "$@"
    install_args=("${option_args[@]}")
}

# Install tool NAME (or NAME@VERSION) and record it in TOOLSHED_STATE_DIR. The selection says why a version was chosen:
# `update` (TOOLSHED_INSTALL_SELECTION, set by `toolshed update`), `dependency` (installed by another tool's install),
# `version` (NAME@VERSION), `override` (TOOLSHED_OVERRIDE_TOOL_VERSION), `as-of=TIME` (TOOLSHED_AS_OF) or `default`.
# A user's explicit selection pins the tool (`record_pin`); an install without one removes the pin.
install_tool() {
    local request=$1 name=${1%%@*} version='' requested='' selection output nested=${TOOLSHED_INSTALL_PARENT:-}
    shift
    [[ $request != *@* ]] || requested=${request#*@}
    load_tool "$name"
    if [[ $request == *@* ]]; then
        [[ ${tool[detect]} != none ]] || _installer_fail "$name has no recorded versions to select."
        version_valid "$requested" && [[ $requested == "${tool[version_prefix]:-}"* ]] ||
            _installer_fail "Invalid $name version: $requested"
        tool[selected]=$requested
    fi
    if [[ ${tool[detect]} != none ]]; then
        version=$(select_tool_version "$@")
        tool[selected]=$version
        check_install_allowed "$name" "$version" "$request"
    fi
    selection=${TOOLSHED_INSTALL_SELECTION:-}
    if [[ -z $selection ]]; then
        if [[ $nested ]]; then selection=dependency
        elif [[ $requested ]]; then selection=version
        elif [[ ${TOOLSHED_OVERRIDE_TOOL_VERSION+x} ]]; then selection=override
        elif [[ ${TOOLSHED_AS_OF:-} ]]; then selection="as-of=$(normalize_time "$TOOLSHED_AS_OF")"
        else selection=default; fi
    fi
    # Only the tool named by the user takes its shared commands (`--default`); dependencies and updates never do.
    if [[ ${TOOLSHED_INSTALL_DEFAULT:-} == 1 && -z $nested && $selection != update ]]; then tool[take_default]=1; fi
    export TOOLSHED_INSTALL_PARENT=${nested:-$name}
    # Hold the flow's messages until the installation is recorded, so a closed stdout cannot skip the record.
    output=$(mktemp "${TMPDIR:-/tmp}/toolshed-output.XXXXXXXX") || _installer_fail 'Cannot create a temporary file.'
    _installer_temp_dirs+=("$output")
    case ${tool[kind]:-} in
        bin) install_bin_tool "$@" > "$output" ;;
        opt) install_opt_tool "$@" > "$output" ;;
        scripted) tool_install "$@" > "$output" ;;
        *) _installer_fail "Invalid kind for tool $name." ;;
    esac
    if [[ $version ]]; then
        record_install "$name" "$version" "$selection" || _installer_fail "$name $version installed, but not recorded."
        case $selection in
            update|dependency) ;;
            default)
                if [[ $(pinned_record "$name") ]]; then
                    rm -f -- "$TOOLSHED_STATE_DIR/pinned/$name" || _installer_fail "Cannot unpin $name."
                    printf '%s: unpinned\n' "$name" >> "$output"
                fi ;;
            *)
                record_pin "$name" "$version" "$selection" || _installer_fail "$name $version installed, but not pinned."
                printf '%s: pinned to %s (%s)\n' "$name" "$version" "$selection" >> "$output" ;;
        esac
    fi
    cat -- "$output"
}

# Succeed when the install replaces another known version (checked by check_install_allowed): its bytes differ
# from the verified executable as expected, so there is nothing to warn about.
replaces_other_version() {
    [[ -n ${tool[installed]:-} && ${tool[installed]} != '?' && ${tool[installed]} != "${tool[selected]:-}" ]]
}

# Install one verified executable into TOOLSHED_BIN_DIR, skipping it when the installed bytes match. For an archive, the
# expected bytes are those of its member, so a repeat install verifies the (cached) archive and compares its member.
install_bin_tool() {
    local name=${tool[name]} version platform key url archive binary
    declare -gA archive_sha256=() binary_sha256=()
    version=$(select_tool_version "$@")
    platform=$(platform_string)
    key="$version/$platform"
    archive_sha256[$key]=$(tool_checksum "$version" "$platform") || _installer_fail "No pinned $name checksum for $key."
    url=$(tool_url "$version" "$platform")
    if [[ ${tool[archive]} == binary ]]; then
        binary_sha256[$key]=${archive_sha256[$key]}
        if ! binary_is_installed "${tool[executable]}" "${binary_sha256[$key]}"; then
            replaces_other_version || warn_if_modified "${tool[executable]}" "${binary_sha256[$key]}"
            archive=$(tool_cache_path "$url" "$version")
            download_verified "$url" "${archive_sha256[$key]}" "$archive"
            stage_tool_executable "$archive" '' binary
            verify_sha256 "$binary" "${binary_sha256[$key]}"
            validate_tool "$binary" "$version"
            install_binary "$binary" "${tool[executable]}"
        fi
    else
        archive=$(tool_cache_path "$url" "$version")
        download_verified "$url" "${archive_sha256[$key]}" "$archive"
        stage_tool_executable "$archive" "$(tool_expand "${tool[member]}" "$version" "$platform")" binary
        binary_sha256[$key]=$(sha256sum < "$binary")
        binary_sha256[$key]=${binary_sha256[$key]%% *}
        if ! binary_is_installed "${tool[executable]}" "${binary_sha256[$key]}"; then
            replaces_other_version || warn_if_modified "${tool[executable]}" "${binary_sha256[$key]}"
            validate_tool "$binary" "$version"
            install_binary "$binary" "${tool[executable]}"
        fi
    fi
    link_binary "${tool[executable]}"
    link_tool_entries ''
    printf '%s %s is installed in %s\n' "$name" "$version" "$TOOLSHED_EXEC_DIR"
    print_tool_license "$version"
    ! has_hook tool_after_install || tool_after_install "$version"
}

# Stage in OUTPUT_VARIABLE the verified archive of the loaded tool's VERSION for PLATFORM with digest CHECKSUM: the
# cached download, else (unless TOOLSHED_OFFLINE) a new one. Call directly, not in a subshell.
verified_tool_archive() {
    local _version=$1 _platform=$2 _checksum=$3 _url
    local -n _archive_output=$4
    _url=$(tool_url "$_version" "$_platform")
    _archive_output=$(tool_cache_path "$_url" "$_version")
    [[ -f $_archive_output || -z ${TOOLSHED_OFFLINE:-} ]] ||
        _installer_fail "Cannot verify ${tool[name]} $_version offline: its download is not cached."
    download_verified "$_url" "$_checksum" "$_archive_output"
}

# Print the installed version of tool NAME (loaded into `tool`); fail when it is not installed or unknown.
installed_tool_version() {
    load_tool "$1"
    [[ ${tool[detect]} != none ]] || _installer_fail "$1 has no recorded versions."
    tool[installed]=$(detect_version)
    [[ ${tool[installed]} ]] || _installer_fail "$1 is not installed."
    [[ ${tool[installed]} != '?' ]] || _installer_fail "$1 is installed, but its version is unknown."
    printf '%s\n' "${tool[installed]}"
}

# Verify the installation of tool NAME and print its version (`toolshed version --verify`). A `bin` executable must have the verified bytes (the
# recorded digest, or the one in the verified archive); every file of an `opt` package's verified archive must be
# installed unchanged (files added later, such as global npm packages, are allowed); then the version check runs.
# `verify=version` (packages built from source) and scripted tools without a `tool_verify VERSION` hook only get
# the version check, which is reported on stderr.
verify_tool() {
    local name=$1 version platform checksum archive binary expected home staging root differences
    local default='{opt}/{name}/{version}'
    installed_tool_version "$name" > /dev/null
    version=${tool[installed]}
    platform=$(platform_string)
    checksum=$(tool_checksum "$version" "$platform") || _installer_fail "$name $version is not recorded for $platform."
    case ${tool[kind]}:${tool[verify]:-} in
        bin:)
            if [[ ${tool[archive]} == binary ]]; then
                expected=$checksum
            else
                verified_tool_archive "$version" "$platform" "$checksum" archive
                stage_tool_executable "$archive" "$(tool_expand "${tool[member]}" "$version" "$platform")" binary
                expected=$(sha256sum < "$binary")
                expected=${expected%% *}
            fi
            binary_is_installed "${tool[executable]}" "$expected" || _installer_fail \
                "$TOOLSHED_EXEC_DIR/${tool[executable]} is not the verified $name $version; toolshed install --force-update $name reinstalls it."
            [[ $(readlink -- "$TOOLSHED_BIN_DIR/${tool[executable]}") == "$TOOLSHED_EXEC_DIR/${tool[executable]}" ]] ||
                _installer_fail "$TOOLSHED_BIN_DIR/${tool[executable]} does not link to it; toolshed install $name repairs it."
            validate_tool "$TOOLSHED_EXEC_DIR/${tool[executable]}" "$version" ;;
        opt:)
            ! has_hook tool_vars || tool_vars "$version"
            home=$(tool_expand "${tool[home]:-$default}" "$version" "$platform")
            [[ -d $home ]] || _installer_fail "Missing $name package: $home"
            verified_tool_archive "$version" "$platform" "$checksum" archive
            _installer_require diff
            stage_directory staging
            extract_package "$archive" "$staging" "$version" "$platform"
            tool_root "$staging" "$version" "$platform" root
            ! has_hook tool_prepare || tool_prepare "$staging/$root"
            differences=$(diff -rq --no-dereference -- "$staging/$root" "$home" 2>&1 | grep -v "^Only in $home" || true)
            [[ -z $differences ]] || _installer_fail "$home is not the verified $name $version package:
${differences//"$staging/$root"/archive}"
            validate_tool "$home" "$version" ;;
        scripted:)
            if has_hook tool_verify; then tool_verify "$version"
            else printf '%s: only the version was checked\n' "$name" >&2; fi ;;
        *)
            printf '%s: only the version was checked\n' "$name" >&2
            if [[ ${tool[kind]} == opt ]]; then
                ! has_hook tool_vars || tool_vars "$version"
                validate_tool "$(tool_expand "${tool[home]:-$default}" "$version" "$platform")" "$version"
            fi ;;
    esac
    printf '%s\n' "$version"
}

# Remove the loaded tool's other version homes in TOOLSHED_OPT_DIR/<name> once VERSION is installed and linked:
# only versions of its line (version_prefix), never the pinned one or one a link in TOOLSHED_BIN_DIR still points
# into (another line's default commands). TOOLSHED_KEEP_VERSIONS=1 keeps them all.
prune_old_versions() {
    local version=$1 directory old pin link
    [[ ${TOOLSHED_KEEP_VERSIONS:-} != 1 ]] || return 0
    pin=$(pinned_record "${tool[name]}")
    pin=${pin%%|*}
    for directory in "$TOOLSHED_OPT_DIR/${tool[name]}"/*; do
        old=${directory##*/}
        [[ -d $directory && ! -L $directory && $old != "$version" && $old != "$pin" ]] || continue
        version_valid "$old" && [[ $old == "${tool[version_prefix]:-}"* ]] || continue
        for link in "$TOOLSHED_BIN_DIR"/*; do
            [[ ! -L $link || $(readlink -m -- "$link") != "$(readlink -m -- "$directory")"/* ]] || continue 2
        done
        rm -rf -- "$directory" && printf 'removed old %s %s\n' "${tool[name]}" "$old"
    done
}

# Install a multi-file package into its versioned home; an existing home is validated, never replaced.
install_opt_tool() {
    local name=${tool[name]} version platform checksum url archive staging home root default='{opt}/{name}/{version}'
    version=$(select_tool_version "$@")
    platform=$(platform_string)
    checksum=$(tool_checksum "$version" "$platform") || _installer_fail "No pinned $name checksum for $version/$platform."
    ! has_hook tool_vars || tool_vars "$version"
    home=$(tool_expand "${tool[home]:-$default}" "$version" "$platform")
    ! has_hook tool_before_install || tool_before_install "$version"
    if [[ -e $home || -L $home ]]; then
        validate_tool "$home" "$version"
    else
        url=$(tool_url "$version" "$platform")
        archive=$(tool_cache_path "$url" "$version")
        download_verified "$url" "$checksum" "$archive"
        _installer_require mkdir mv
        mkdir -p -- "${home%/*}"
        stage_directory staging "${home%/*}"
        extract_package "$archive" "$staging" "$version" "$platform"
        tool_root "$staging" "$version" "$platform" root
        ! has_hook tool_prepare || tool_prepare "$staging/$root"
        validate_tool "$staging/$root" "$version"
        [[ ! -e $home && ! -L $home ]] || _installer_fail "Destination appeared during staging: $home"
        if [[ $root == . ]]; then mv -T -- "$staging" "$home"; else mv -T -- "$staging/$root" "$home"; fi
    fi
    link_tool_entries "$home"
    prune_old_versions "$version"
    printf '%s %s is installed in %s\n' "$name" "$version" "$home"
    print_tool_license "$version"
    ! has_hook tool_after_install || tool_after_install "$version"
}
