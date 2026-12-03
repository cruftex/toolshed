#!/usr/bin/env bash
# `toolshed available|installed|update|discover`: report and update the tools in the configured locations.
# Functions only; source after lib/install.sh and lib/tool.sh. Commands that touch installations need toolshed_init.

declare -gA installed=()

# Print TEXT without leading and trailing whitespace.
trim() {
    local text=$1
    text=${text#"${text%%[![:space:]]*}"}
    printf '%s' "${text%"${text##*[![:space:]]}"}"
}

# Print the first standalone version of SCHEME (default: the loaded tool's) in TEXT, not part of a longer dotted
# number, in its recorded form; or nothing. JEP 322 versions are printed without trailing zero parts (25 for 25.0.0).
version_in() {
    local scheme=${2:-} body pattern
    [[ $scheme ]] || scheme=$(tool_version_scheme)
    case $scheme in
        jdk-jep322) body='[0-9]+(\.[0-9]+){0,4}' ;;
        *) body=$(version_regex "$scheme") || return ;;
    esac
    pattern="(^|[^0-9.])($body)([^0-9.]|$)"
    [[ $1 =~ $pattern ]] || return 0
    if [[ $scheme == jdk-jep322 ]]; then jdk_recorded_version "${BASH_REMATCH[2]}"
    else printf '%s\n' "${BASH_REMATCH[2]}"; fi
}

# Succeed if version A is higher than version B.
version_greater() {
    [[ $1 != "$2" && $(printf '%s\n' "$1" "$2" | version_max) == "$1" ]]
}

# Print whether INSTALLED should be changed to KNOWN: yes (it differs, in either direction), no, or unknown.
version_status() {
    if [[ $1 == '?' || -z $2 ]]; then echo unknown
    elif [[ $1 == "$2" ]]; then echo no
    else echo yes; fi
}

# Print the names of all tool descriptors, in C collation order.
tool_names() {
    local file
    for file in "$toolshed_root"/tools/*.sh; do
        file=${file##*/}
        printf '%s\n' "${file%.sh}"
    done | LC_ALL=C sort
}

# Print the version that executable PATH reports when run with ARGS and the caller's `version_env` assignments:
# `?` when it fails or prints none, nothing when PATH is not an executable file.
executable_version() {
    local path=$1 output version=''
    local -a vars=()
    shift
    [[ -f $path && -x $path ]] || return 0
    read -ra vars <<< "${version_env:-}"
    if output=$(timeout 15 env "${vars[@]}" "$path" "$@" 2>&1 < /dev/null); then
        version=$(version_in "$output")
    fi
    printf '%s\n' "${version:-?}"
}

# Print the installed version of the loaded tool: nothing when absent, `?` when it cannot be determined.
detect_version() {
    local executable="$TOOLSHED_BIN_DIR/${tool[executable]}" version='' path home output version_env=${tool[version_env]:-}
    local -a args=() versions=()
    case ${tool[detect]} in
        run)
            read -ra args <<< "${tool[version_args]}"
            executable_version "$executable" "${args[@]}" ;;
        digest) # No version flag: identify the verified bytes by their recorded digest.
            [[ -f $executable && -x $executable ]] || return 0
            if path=$(artifact_rows "${tool[table]}") && output=$(sha256sum < "$executable") &&
                    home=$(platform_string 2> /dev/null); then
                version=$(awk -F'|' -v d="${output%% *}" -v a="/$home/binary" '$2 == a && $3 == d {print $1}' <<< "$path" |
                    version_max)
            fi
            printf '%s\n' "${version:-?}" ;;
        link) # The version is the linked package directory: <opt>/<table>/<version>/<dir>/<executable>.
            [[ -f $executable && -x $executable ]] || return 0
            path=$(readlink -f -- "$executable")
            home=$(readlink -m -- "$TOOLSHED_OPT_DIR/${tool[table]}")
            version=${path#"$home"/}
            version=${version%%/*}
            if [[ $path == "$home"/* && ${path#"$home"/} =~ ^[^/]+/[^/]+/[^/]+$ ]] && version_valid "$version"; then
                printf '%s\n' "$version"
            else
                echo '?'
            fi ;;
        dirs) # The newest version-named directory in <opt>/<table>.
            for path in "$TOOLSHED_OPT_DIR/${tool[table]}"/*; do
                ! version_valid "${path##*/}" || versions+=("${path##*/}")
            done
            (( ${#versions[@]} == 0 )) || printf '%s\n' "${versions[@]}" | version_max ;;
        nvm)
            path="${TOOLSHED_NVM_DIR:-.}/nvm.sh"
            [[ -f $path ]] || return 0
            if output=$(NVM_DIR=${TOOLSHED_NVM_DIR:-.} timeout 15 bash -c 'source "$1" --no-use; nvm --version' _ "$path" \
                    2>&1 < /dev/null); then
                version=$(version_in "$output")
            fi
            printf '%s\n' "${version:-?}" ;;
    esac
}

# Detect every installed tool into the `installed` array (name → version or `?`).
detect_installed() {
    local name version
    installed=()
    while IFS= read -r name; do
        tool_settings "$name"
        version=$(detect_version)
        [[ -z $version ]] || installed[$name]=$version
    done < <(tool_names)
}

# Print the version the loaded tool should be at: `default_version` for DELAY_DAYS, where the installed version
# (if any) stays eligible so repairs work.
target_version() {
    default_version "${1:-0}" "${installed[${tool[name]}]:-}"
}

# Print every recorded version of the loaded tool, ascending.
recorded_versions() {
    local rows version
    rows=$(artifact_rows "${tool[table]}") || return
    [[ $rows ]] || return 0
    awk -F'|' '$2 !~ /\/license$/ {print $1}' <<< "$rows" | while IFS= read -r version; do
        [[ $version != "${tool[version_prefix]:-}"* ]] || ! version_valid "$version" || printf '%s\n' "$version"
    done | sort -uV
}

# Print the names of the tools that have recorded versions (every descriptor except detect=none).
versioned_tool_names() {
    local name
    while IFS= read -r name; do
        tool_settings "$name"
        [[ ${tool[detect]} == none ]] || printf '%s\n' "$name"
    done < <(tool_names)
}

# Print TAB-separated rows from stdin as left-aligned columns, two spaces apart (the last column is not padded).
print_columns() {
    awk -F'\t' '{ rows[NR] = $0; if (NF > columns) columns = NF
                  for (i = 1; i <= NF; i++) if (length($i) > width[i]) width[i] = length($i) }
        END { for (r = 1; r <= NR; r++) { n = split(rows[r], cell, "\t"); line = ""
                  for (i = 1; i <= n; i++) line = line (i < n ? sprintf("%-" width[i] + 2 "s", cell[i]) : cell[i])
                  sub(/ +$/, "", line); print line } }'
}

# `toolshed available`: each tool's default version, its installed version and how many versions are recorded.
shed_available() {
    local name version delay
    delay=$(delay_days) || return
    {
        printf 'TOOL\tDEFAULT\tINSTALLED\tVERSIONS\n'
        while IFS= read -r name; do
            tool_settings "$name"
            version=$(detect_version)
            printf '%s\t%s\t%s\t%s\n' "$name" "$(default_version "$delay")" "${version:--}" "$(recorded_versions | wc -l)"
        done < <(versioned_tool_names)
    } | print_columns
}

shed_discoverable() {
    local name
    while IFS= read -r name; do
        tool_settings "$name"
        [[ ${tool[discover]:-} == none ]] || printf '%s\n' "$name"
    done < <(tool_names)
}

# Print the UPDATE cell of `toolshed installed`: what `toolshed update` would install. `-` when the tool is current or
# PINNED (update skips it), the default version KNOWN when it differs (`KNOWN (older)` when the default moved back:
# --as-of, a delay or an older release), `?` when either version is unknown.
update_cell() {
    local current=$1 known=$2 pinned=${3:-}
    if [[ $pinned ]]; then echo -; return; fi
    case $(version_status "$current" "$known") in
        no) echo - ;;
        unknown) echo '?' ;;
        *) if version_greater "$known" "$current"; then echo "$known"; else echo "$known (older)"; fi ;;
    esac
}

# Print the newest version of the loaded tool recorded complete for this platform, whatever the delay or reference
# time, or `-` when there is none.
latest_version() {
    local platform version
    platform=$(platform_string 2> /dev/null) || { echo -; return; }
    version=$(complete_versions "$platform" | awk '{print $1}' | while IFS= read -r version; do
        ! version_valid "$version" || printf '%s\n' "$version"; done | version_max)
    printf '%s\n' "${version:--}"
}

# Print the shared commands (`default_links`, see claim_default_link) that tool NAME provides, space-separated.
default_commands() {
    local path owner
    local -a commands=()
    for path in "${TOOLSHED_STATE_DIR:-}"/defaults/*; do
        [[ -f $path && ${path##*/} != .* ]] || continue
        read -r owner < "$path" || continue
        [[ $owner != "$1" ]] || commands+=("${path##*/}")
    done
    printf '%s\n' "${commands[*]}"
}

# `toolshed installed`: each installed tool's version (marked when pinned), what `toolshed update` would install
# (UPDATE), the newest recorded version (AVAILABLE) and, for release lines that share commands such as node or mvn,
# whether the line is the default and for which commands.
shed_installed() {
    local name default commands pinned delay
    delay=$(delay_days) || return
    detect_installed
    if (( ${#installed[@]} == 0 )); then
        echo 'No installed tools found in configured locations.'
        return 0
    fi
    {
        printf 'TOOL\tINSTALLED\tUPDATE\tAVAILABLE\tDEFAULT\n'
        while IFS= read -r name; do
            tool_settings "$name"
            default=-
            if [[ ${tool[default_links]:-} ]]; then
                commands=$(default_commands "$name")
                if [[ $commands ]]; then default="yes ($commands)"; else default=no; fi
            fi
            pinned=$(pinned_record "$name")
            printf '%s\t%s\t%s\t%s\t%s\n' "$name" "${installed[$name]}${pinned:+ (pinned)}" \
                "$(update_cell "${installed[$name]}" "$(target_version "$delay")" "$pinned")" "$(latest_version)" "$default"
        done < <(printf '%s\n' "${!installed[@]}" | LC_ALL=C sort | awk 'NF')
    } | print_columns
}

# Succeed if `toolshed update`/`available`/`installed` should pull checkout ROOT first: not offline, and a git
# checkout whose branch tracks an upstream (a local branch has nothing to pull).
wants_pull() {
    [[ -e $1/.git && -z ${TOOLSHED_OFFLINE:-} ]] && git -C "$1" rev-parse --abbrev-ref '@{u}' > /dev/null 2>&1
}

# Fast-forward git checkout ROOT to its upstream. Messages go to stderr, keeping stdout for the command's output.
pull_checkout() {
    printf 'Updating Toolshed checkout...\n' >&2
    git -C "$1" pull --ff-only >&2 || {
        printf 'toolshed: git pull failed\n' >&2
        return 1
    }
}

# Succeed if VERSION of tool NAME is recorded complete for this platform, so installing it needs no new metadata.
version_recorded() {
    local platform
    tool_settings "$1"
    platform=$(platform_string 2> /dev/null) || return 1
    complete_versions "$platform" | awk -v version="$2" '$1 == version { found = 1 } END { exit !found }'
}

# `toolshed update DELAY_DAYS` installs the default version (as of TOOLSHED_AS_OF or a release's time) of each installed,
# unpinned tool and records it, also when that moves a tool back;
# `toolshed discover` looks for new releases of each installed tool. NVM goes first; failures make the result 1.
# `toolshed update DELAY_DAYS TOOL[@VERSION]...` updates only the named installed tools; TOOL@VERSION is an explicit
# selection that installs VERSION and pins it, like `toolshed install --force-update TOOL@VERSION`.
# `toolshed discover 0 --all` checks every tool with a release discovery, installed or not.
shed_run() {
    local command=$1 delay=${2:-0} name version known found errors staging status pin request all='' failures=0
    local -A requested=()
    local -a names=()
    shift 2 || shift
    detect_installed
    if [[ $command == discover && ${1:-} == --all ]]; then
        all=1
        shift
        mapfile -t names < <(shed_discoverable)
    fi
    for request in "$@"; do
        names+=("${request%%@*}")
        [[ $request != *@* ]] || requested[${request%%@*}]=${request#*@}
    done
    if [[ -z $all ]] && (( ! $# )); then
        (( ${#installed[@]} )) || echo 'No installed tools found in configured locations.'
        [[ ! ${installed[nvm]+x} ]] || names+=(nvm)
        mapfile -t -O "${#names[@]}" names < <(printf '%s\n' "${!installed[@]}" | awk 'NF && $0 != "nvm"' | LC_ALL=C sort)
    fi
    stage_directory staging
    for name in "${names[@]}"; do
        if [[ ! ${installed[$name]+x} && -z $all ]]; then
            echo "$name: not installed; skipped" >&2
            failures=1
            continue
        fi
        version=${installed[$name]:-}
        if [[ ${requested[$name]+x} ]]; then
            known=${requested[$name]}
            echo "$name: installing $known..."
            status=0
            found=$(TOOLSHED_FORCE_UPDATE=1 "$toolshed_root/lib/install-tool.sh" "$name@$known" 2> "$staging/errors") ||
                status=$?
            errors=$(trim "$(< "$staging/errors")")
            [[ -z $errors ]] || printf '%s\n' "$errors" >&2
            if (( status )); then
                echo "$name: failed" >&2
                failures=1
            else
                installed[$name]=$known
                echo "$name: installed $known (pinned)"
            fi
            continue
        fi
        if [[ $version == '?' && -z $all ]]; then
            echo "$name: version unknown; skipped" >&2
            failures=1
            continue
        fi
        tool_settings "$name"
        if [[ $command == update && $(pinned_record "$name") ]]; then
            pin=$(pinned_record "$name")
            echo "$name: pinned to ${pin%%|*} (${pin#*|}); skipped (toolshed install --force-update $name unpins)"
            continue
        fi
        if [[ $command == update ]]; then
            known=$(target_version "$delay")
            if [[ -z $known ]]; then
                echo "$name: no compatible recorded version; skipped" >&2
                failures=1
                continue
            fi
            case $(version_status "$version" "$known") in
                no) # Already there: record an installation from before bookkeeping without reinstalling it.
                    if [[ $(installed_record "$name") != "$known" ]] && ! record_install "$name" "$known" detected; then
                        echo "$name: could not record $known" >&2
                        failures=1
                    fi
                    echo "$name: $version is current"
                    continue ;;
            esac
            echo "$name: installing $known..."
            status=0
            found=$(TOOLSHED_OVERRIDE_TOOL_VERSION=$known TOOLSHED_INSTALL_SELECTION=update TOOLSHED_FORCE_UPDATE=1 \
                "$toolshed_root/lib/install-tool.sh" "$name" 2> "$staging/errors") || status=$?
        else
            if [[ ${tool[discover]:-} == none ]]; then
                echo "$name: no internet updater available; skipped"
                continue
            fi
            echo "$name: checking for releases..."
            status=0
            found=$(env -u TOOLSHED_OVERRIDE_TOOL_VERSION "$toolshed_root/lib/discover-tool.sh" "$name" 2> "$staging/errors") ||
                status=$?
        fi
        errors=$(trim "$(< "$staging/errors")")
        if [[ $command == discover ]] && (( status == 75 )); then # rate limited (_installer_download)
            [[ -z $errors ]] || printf '%s\n' "$errors" >&2
            echo "$name: rate limited; skipped" >&2
            continue
        fi
        if (( status )); then
            echo "$name: failed" >&2
            [[ $command != update ]] || record_install "$name" "$known" update failed ||
                echo "$name: could not log the failure" >&2
            [[ -z $errors ]] || printf '%s\n' "$errors" >&2
            failures=1
            continue
        fi
        [[ -z $errors ]] || printf '%s\n' "$errors" >&2
        if [[ $command == update ]]; then
            installed[$name]=$known
            echo "$name: installed $known"
        else
            found=$(trim "$found")
            if ! version_valid "$found"; then
                echo "$name: updater returned an invalid version" >&2
                failures=1
            elif [[ -z $version ]]; then
                echo "$name: $found recorded and cached (not installed)"
            elif [[ $version == '?' ]]; then
                echo "$name: $found recorded and cached (installed version unknown)"
            elif version_greater "$found" "$version"; then
                echo "$name: $found available and cached (installed $version)"
            else
                echo "$name: no newer release (installed $version, latest $found)"
            fi
        fi
    done
    return "$failures"
}

# Group the README catalog by purpose. tool_names supplies sorted rows within each category.
readme_tools_table() {
    local name category tag labels strategy home
    local -a tags
    local -A rows=()
    while IFS= read -r name; do
        tool_settings "$name"
        category=${tool[category]:-}
        [[ $category && ${tool[description]:-} && ${tool[tags]:-} ]] ||
            _installer_fail "Missing catalog settings for $name"
        read -ra tags <<< "${tool[tags]}"
        labels=
        for tag in "${tags[@]}"; do
            labels+="${labels:+ }\`$tag\`"
        done
        case ${tool[kind]} in
            bin) strategy='Verified executable in bin' ;;
            opt)
                strategy='Verified package in opt'
                if [[ ${tool[home]:-} ]]; then
                    home=$(TOOLSHED_NVM_DIR='$TOOLSHED_NVM_DIR' TOOLSHED_OPT_DIR='$TOOLSHED_OPT_DIR' \
                        tool_expand "${tool[home]}" '<version>')
                    strategy="Verified package in \`$home\`"
                fi
                [[ -z ${tool[links]:-} ]] || strategy+=', entry points linked in bin'
                ;;
            scripted)
                strategy=${tool[strategy]:-}
                [[ $strategy ]] || _installer_fail "Missing install strategy for $name"
                ;;
            *) _installer_fail "Unknown install kind for $name" ;;
        esac
        if [[ -f $toolshed_root/profile.d/$name.sh ]]; then
            strategy+=" (source [\`profile.d/$name.sh\`](profile.d/$name.sh))"
        fi
        rows[$category]+="| [$name](tools/$name.sh) | ${tool[description]} | $labels | $strategy |"$'\n'
    done < <(tool_names)

    while IFS= read -r category; do
        printf '\n### %s\n\n' "$category"
        printf '%s\n' '| Tool | Description | Tags | Install scheme |' '| --- | --- | --- | --- |'
        printf '%s' "${rows[$category]}"
    done < <(printf '%s\n' "${!rows[@]}" | LC_ALL=C sort)
}

# `toolshed log [TOOL]`: print the local install log, optionally only the lines of TOOL.
shed_log() {
    local path="$TOOLSHED_STATE_DIR/install.log"
    [[ -f $path ]] || { echo 'No installations recorded.'; return 0; }
    if (( $# )); then
        awk -F'|' -v tool="$1" 'NR == 1 || $2 == tool' "$path"
    else
        cat -- "$path"
    fi
}
