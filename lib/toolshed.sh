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

shed_table() {
    printf '%s\n' "$toolshed_root/metadata/artifacts/${tool[table]}.psv"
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

# Print the version of every installed Node.js release of the loaded node tool (`?` when unreadable).
node_versions() {
    local path prefix="v${tool[name]#node}" version_env=''
    for path in "${TOOLSHED_NVM_DIR:-.}/versions/node/$prefix".*; do
        [[ ${path##*/} =~ ^${prefix}\.[0-9]+\.[0-9]+$ ]] || continue
        executable_version "$path/bin/node" --version
    done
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
            path=$(shed_table)
            if [[ -f $path ]] && output=$(sha256sum < "$executable") && home=$(platform_string 2> /dev/null); then
                version=$(awk -F'|' -v d="${output%% *}" -v a="/$home/binary" '$2 == a && $3 == d {print $1}' "$path" |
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
        node)
            mapfile -t versions < <(node_versions)
            (( ${#versions[@]} )) || return 0
            version=$(printf '%s\n' "${versions[@]}" | awk '$0 != "?"' | version_max)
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
    local table version
    table=$(shed_table)
    [[ -f $table ]] || return 0
    awk -F'|' 'NR > 1 && $2 !~ /\/license$/ {print $1}' "$table" | while IFS= read -r version; do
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

shed_available() {
    local name version delay
    delay=$(delay_days) || return
    printf '%-12s %-16s %-16s %s\n' TOOL DEFAULT INSTALLED 'RECORDED VERSIONS'
    while IFS= read -r name; do
        tool_settings "$name"
        version=$(detect_version)
        printf '%-12s %-16s %-16s %s\n' "$name" "$(default_version "$delay")" "${version:--}" \
            "$(recorded_versions | wc -l)"
    done < <(versioned_tool_names)
}

shed_discoverable() {
    local name
    while IFS= read -r name; do
        tool_settings "$name"
        [[ ${tool[discover]:-} == none ]] || printf '%s\n' "$name"
    done < <(tool_names)
}

shed_installed() {
    local name known shown status
    detect_installed
    printf '%-12s %-16s %-16s %-16s %s\n' TOOL INSTALLED RECORDED KNOWN UPDATE
    while IFS= read -r name; do
        tool_settings "$name"
        known=$(target_version)
        shown=${installed[$name]}
        if [[ ${tool[detect]} == node ]]; then
            shown=$(node_versions | awk '$0 != "?"' | sort -rV; node_versions | awk '$0 == "?"')
            shown=${shown//$'\n'/,}
        fi
        status=$(version_status "${installed[$name]}" "$known")
        [[ -z $(pinned_record "$name") ]] || status=pinned
        printf '%-12s %-16s %-16s %-16s %s\n' "$name" "$shown" "$(installed_record "$name" | grep . || echo -)" \
            "${known:-unavailable}" "$status"
    done < <(printf '%s\n' "${!installed[@]}" | LC_ALL=C sort | awk 'NF')
    (( ${#installed[@]} )) || echo 'No installed tools found in configured locations.'
    shed_default_commands
}

# Print which tool provides each shared command (`default_links`, see claim_default_link), grouped by tool.
shed_default_commands() {
    local path owner
    local -A commands=()
    for path in "${TOOLSHED_STATE_DIR:-}"/defaults/*; do
        [[ -f $path && ${path##*/} != .* ]] || continue
        read -r owner < "$path" || continue
        commands[$owner]+="${commands[$owner]:+, }${path##*/}"
    done
    (( ${#commands[@]} )) || return 0
    printf '\nDefault commands (change with toolshed install --default TOOL):\n'
    for owner in $(printf '%s\n' "${!commands[@]}" | LC_ALL=C sort); do
        printf '  %s: %s\n' "$owner" "${commands[$owner]}"
    done
}

# `toolshed update DELAY_DAYS` installs the default version (as of TOOLSHED_AS_OF or a release's time) of each installed,
# unpinned tool and records it, also when that moves a tool back;
# `toolshed discover` looks for new releases of each installed tool. NVM goes first; failures make the result 1.
shed_run() {
    local command=$1 delay=${2:-0} name version known found errors staging status pin failures=0
    detect_installed
    (( ${#installed[@]} )) || echo 'No installed tools found in configured locations.'
    stage_directory staging
    while IFS= read -r name <&3; do
        version=${installed[$name]}
        if [[ $version == '?' ]]; then
            echo "$name: version unknown; skipped" >&2
            failures=1
            continue
        fi
        tool_settings "$name"
        if [[ $command == update && $(pinned_record "$name") ]]; then
            pin=$(pinned_record "$name")
            echo "$name: pinned to ${pin%%|*} (${pin#*|}); skipped"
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
            if [[ $name == node24 && ${installed[nvm]:-} != "$(tool_settings nvm; target_version "$delay")" ]]; then
                echo 'node24: configured NVM version must be repaired or upgraded first; skipped' >&2
                failures=1
                continue
            fi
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
            elif version_greater "$found" "$version"; then
                echo "$name: $found available and cached (installed $version)"
            else
                echo "$name: no newer release (installed $version, latest $found)"
            fi
        fi
    done 3< <(if [[ ${installed[nvm]+x} ]]; then echo nvm; fi
             printf '%s\n' "${!installed[@]}" | awk 'NF && $0 != "nvm"' | LC_ALL=C sort)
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
