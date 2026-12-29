#!/usr/bin/env bash
# Shared helpers for Bash installers. Sourcing only defines functions; entry points then call
# `toolshed_init` (with `set -euo pipefail`) to load `lib/env.sh` and install the cleanup traps.

_installer_library_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
declare -a _installer_temp_dirs=()

_installer_cleanup() {
    local directory
    for directory in "${_installer_temp_dirs[@]}"; do
        rm -rf -- "$directory"
    done
}

# Load the configured directories and own temporary-file cleanup for this process.
toolshed_init() {
    source "$_installer_library_dir/env.sh"
    : "${TOOLSHED_DOWNLOAD_DIR:?}" "${TOOLSHED_BIN_DIR:?}" "${TOOLSHED_EXEC_DIR:?}" "${TOOLSHED_OPT_DIR:?}" \
        "${TOOLSHED_STATE_DIR:?}"
    trap _installer_cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
}

_installer_fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

_installer_require() {
    local utility
    for utility in "$@"; do
        command -v "$utility" >/dev/null 2>&1 || _installer_fail "Required utility not found: $utility"
    done
}

platform_string() {
    "$_installer_library_dir/platform.sh"
}

require_platform() {
    _installer_require uname
    [[ $(uname -s) == "$1" && $(uname -m) == "$2" ]] ||
        _installer_fail "This installer requires $1 $2."
    if [[ $1 == Linux ]]; then
        _installer_require getconf
        getconf GNU_LIBC_VERSION >/dev/null 2>&1 || _installer_fail 'This installer requires glibc.'
    fi
}

_installer_check_sha256() {
    local actual
    actual=$(sha256sum < "$1") || return 1
    [[ ${actual%% *} == "$2" ]]
}

verify_sha256() {
    _installer_require sha256sum
    [[ $2 =~ ^[0-9a-f]{64}$ ]] || _installer_fail 'Expected a lowercase SHA-256 digest.'
    _installer_check_sha256 "$1" "$2" || _installer_fail "SHA-256 verification failed: $1"
}

# Version schemes: how a tool writes its versions (descriptor setting `version_scheme`, default semver2), as
# unanchored EREs; see "Version schemes" in README.md. All schemes are dotted numbers, so `sort -V` orders them
# (missing parts count as zero).
#   semver2     SemVer 2.0.0 version core MAJOR.MINOR.PATCH, without pre-release or build parts
#   jdk-jep322  JEP 322 FEATURE.INTERIM.UPDATE[.PATCH[.EXTRA]], recorded with at least three parts (GA 25 is 25.0.0)
#   major-minor MAJOR.MINOR[.PATCH], recorded as given (async-profiler 4.6, 4.2.1)
#   date        YYYY.MM.DD, for builds the publisher only dates (hsdis: its download's Last-Modified day)
# Record versions the way the product numbers them, from the publisher's own fields, never a lossy form: SemVer has no
# fourth part, and Adoptium's `semver` field gives Temurin 25.0.5.1 as 25.0.5+100000002, which SemVer compares equal to
# 25.0.5. Java 25 therefore uses jdk-jep322; Java 8 predates JEP 322 and uses semver2 in Adoptium's 8.0.<update> form.
# A new scheme goes here and into README's "Version schemes" table.
declare -gA version_scheme_regex=(
    [semver2]='[0-9]+\.[0-9]+\.[0-9]+'
    [jdk-jep322]='[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+){0,2}'
    [major-minor]='[0-9]+\.[0-9]+(\.[0-9]+)?'
    [date]='[0-9]{4}\.[0-9]{2}\.[0-9]{2}'
)

# Print the loaded tool's version scheme, or semver2 when no tool is loaded.
tool_version_scheme() {
    local declaration
    declaration=$(declare -p tool 2>/dev/null) || true
    if [[ $declaration == 'declare -A'* ]]; then
        printf '%s\n' "${tool[version_scheme]:-semver2}"
    else
        echo semver2
    fi
}

# Print the unanchored ERE of SCHEME (default: the loaded tool's scheme); an unknown scheme fails.
version_regex() {
    local scheme=${1:-}
    [[ $scheme ]] || scheme=$(tool_version_scheme)
    [[ -n ${version_scheme_regex[$scheme]+x} ]] || _installer_fail "Unknown version scheme: $scheme"
    printf '%s\n' "${version_scheme_regex[$scheme]}"
}

# Succeed if VERSION is valid in SCHEME (default: the loaded tool's scheme); an unknown scheme fails.
version_valid() {
    local scheme=${2:-}
    [[ $scheme ]] || scheme=$(tool_version_scheme)
    [[ -n ${version_scheme_regex[$scheme]+x} ]] || _installer_fail "Unknown version scheme: $scheme"
    [[ $1 =~ ^${version_scheme_regex[$scheme]}$ ]]
}

# Print a recorded jdk-jep322 VERSION as the JDK reports it: JEP 322 omits trailing zero parts (25.0.0 is 25).
jdk_display_version() {
    local version=$1
    while [[ $version =~ ^(.+)\.0$ ]]; do
        version=${BASH_REMATCH[1]}
    done
    printf '%s\n' "$version"
}

# Print a JEP 322 version as recorded: padded with zero parts to at least three (25 is 25.0.0).
jdk_recorded_version() {
    local version=$1
    while [[ $version != *.*.* ]]; do
        version+=.0
    done
    printf '%s\n' "$version"
}

# The checkout's metadata directory (in toolshed_root when lib/tool.sh is loaded).
checkout_metadata_dir() {
    printf '%s/metadata\n' "${toolshed_root:-$_installer_library_dir/..}"
}

# Print the metadata directories to read: the checkout's, then TOOLSHED_METADATA_DIR (where discovery records
# locally, see `lib/env.sh`) unless it is unset or the same directory.
metadata_dirs() {
    local checkout overlay=${TOOLSHED_METADATA_DIR:-}
    checkout=$(checkout_metadata_dir)
    printf '%s\n' "$checkout"
    [[ -z $overlay || $(readlink -m -- "$overlay") == "$(readlink -m -- "$checkout")" ]] || printf '%s\n' "$overlay"
}

# Print the metadata directory discovery records into: TOOLSHED_METADATA_DIR, else the checkout's.
record_metadata_dir() {
    if [[ ${TOOLSHED_METADATA_DIR:-} ]]; then printf '%s\n' "$TOOLSHED_METADATA_DIR"; else checkout_metadata_dir; fi
}

# The checkout's artifact table of TOOL.
artifact_table() {
    printf '%s/artifacts/%s.psv\n' "$(checkout_metadata_dir)" "$1"
}

# Print the artifact rows of TOOL's table, without header and always with five fields
# (version|artifact|sha256|discovered_at|url), merged from the metadata directories (`metadata_dirs`). A key in both
# is one row: the checkout's values (its discovery time wins), empty ones filled from the overlay, so local rows a
# pull has since brought into the checkout are redundant and may be deleted. Different digests or URLs for a key fail
# (status 3), which makes the whole table unusable until resolved. Duplicates within one table are kept, so lookups
# still reject them.
artifact_rows() {
    local directory table
    local -a tables=()
    while IFS= read -r directory; do
        table="$directory/artifacts/$1.psv"
        [[ ! -f $table ]] || tables+=("$table")
    done < <(metadata_dirs)
    (( ${#tables[@]} )) || return 0
    awk 'BEGIN { FS = OFS = "|" }
        FNR == 1 { next }
        {   key = $1 SUBSEP $2
            if ((key in row) && source[key] != FILENAME) {
                i = row[key]
                if (($3 != "" && sha[i] != "" && $3 != sha[i]) || ($5 != "" && url[i] != "" && $5 != url[i])) {
                    printf "Conflicting artifact metadata: %s %s in %s and %s\n", $1, $2, source[key], FILENAME > "/dev/stderr"
                    bad = 1; exit 3
                }
                if (sha[i] == "") sha[i] = $3
                if (at[i] == "") at[i] = $4
                if (url[i] == "") url[i] = $5
                next
            }
            i = ++n; row[key] = i; source[key] = FILENAME
            version[i] = $1; artifact[i] = $2; sha[i] = $3; at[i] = $4; url[i] = $5 }
        END { if (bad) exit 3
              for (i = 1; i <= n; i++) print version[i], artifact[i], sha[i], at[i], url[i] }' "${tables[@]}"
}

# Print the path of the stored license file DIGEST.SUFFIX (SUFFIX txt or name.txt) in the metadata directories; fail
# when there is none.
license_file() {
    local directory
    while IFS= read -r directory; do
        [[ ! -f $directory/license/$1.$2 ]] || { printf '%s\n' "$directory/license/$1.$2"; return 0; }
    done < <(metadata_dirs)
    return 1
}

artifact_checksum() {
    local tool=$1 version=$2 artifact=$3 rows
    rows=$(artifact_rows "$tool") && awk -F'|' -v v="$version" -v a="$artifact" '$1 == v && $2 == a {n++; d = $3}
        END {if (n != 1 || d !~ /^[0-9a-f]{64}$/) exit 1; print d}' <<< "$rows" ||
        { printf 'Cannot select artifact checksum: %s %s %s\n' "$tool" "$version" "$artifact" >&2; return 1; }
}

# Print the download URL recorded for TOOL's VERSION and ARTIFACT in the optional fifth column, or nothing.
artifact_url() {
    local tool=$1 version=$2 artifact=$3 rows
    rows=$(artifact_rows "$tool") && awk -F'|' -v v="$version" -v a="$artifact" '$1 == v && $2 == a {n++; u = $5}
        END {if (n > 1 || u !~ /^(https:\/\/[^ \t|]+)?$/) exit 1; print u}' <<< "$rows" ||
        { printf 'Cannot select artifact URL: %s %s %s\n' "$tool" "$version" "$artifact" >&2; return 1; }
}

load_archive_checksum() {
    local tool=$1 version=$2 platform=$3 digest
    digest=$(artifact_checksum "$tool" "$version" "/$platform/archive/tar.gz") || return 1
    declare -gA archive_sha256=()
    archive_sha256[$version/$platform]=$digest
}

# Succeed if executable NAME in TOOLSHED_EXEC_DIR has digest SHA256: checks bytes and executable permission without
# executing an untrusted local file.
binary_is_installed() {
    _installer_require sha256sum
    [[ -f $TOOLSHED_EXEC_DIR/$1 && ! -L $TOOLSHED_EXEC_DIR/$1 && -x $TOOLSHED_EXEC_DIR/$1 ]] &&
        _installer_check_sha256 "$TOOLSHED_EXEC_DIR/$1" "$2"
}

warn_if_modified() {
    local name=$1 expected=$2 path="$TOOLSHED_EXEC_DIR/$1"
    if [[ -f $path ]] && ! _installer_check_sha256 "$path" "$expected"; then
        printf 'WARNING: installed %s differs from the verified executable.\n' "$name" >&2
    fi
}

# Print directory DIR with symlinks resolved, or without trailing slashes when it does not exist. Builtins only, so it
# works whatever PATH holds.
_installer_resolve_dir() {
    local directory=$1
    if ! (cd -P -- "$directory" 2>/dev/null && pwd); then
        while [[ $directory == */ && $directory != / ]]; do directory=${directory%/}; done
        printf '%s\n' "$directory"
    fi
}

# Warn on stderr when TOOLSHED_BIN_DIR is not a PATH entry (compared after resolving both), and print one command to
# paste that adds it to ~/.bashrc (once) and to the current shell. Toolshed never edits shell profiles itself.
warn_if_bin_dir_not_on_path() {
    local bin entry dir line quoted
    local -a entries=()
    bin=$(_installer_resolve_dir "$TOOLSHED_BIN_DIR")
    IFS=: read -ra entries <<< "${PATH:-}"
    for entry in "${entries[@]}"; do
        [[ -n $entry && $(_installer_resolve_dir "$entry") == "$bin" ]] && return 0
    done
    printf 'Warning: %s is not on your PATH, so the installed commands will not be found.\n' "$TOOLSHED_BIN_DIR" >&2
    # Inside the double-quoted export, these characters would change meaning; then there is no safe command to offer.
    [[ $TOOLSHED_BIN_DIR != *[\"\$\`\\]* ]] || return 0
    # Relative to $HOME when possible, so the .bashrc line is portable.
    if [[ -n ${HOME:-} && $TOOLSHED_BIN_DIR == "$HOME"/* ]]; then
        dir="\$HOME/${TOOLSHED_BIN_DIR#"$HOME"/}"
    else
        dir=$TOOLSHED_BIN_DIR
    fi
    line="export PATH=\"$dir:\$PATH\""
    quoted="'${line//\'/\'\\\'\'}'"
    printf '%s\n' 'Paste this into your shell to add it to ~/.bashrc and use it right away:' '' \
        "grep -qxF $quoted ~/.bashrc 2>/dev/null || printf '%s\\n' $quoted >> ~/.bashrc; $line; hash -r" '' >&2
}

# Preserve the HTTPS host and path as cache directories, rejecting ambiguous paths.
cache_path() {
    local path=${1#https://} target=${2:-}
    [[ $1 == https://* && $path =~ ^[a-zA-Z0-9._~%-]+(/[a-zA-Z0-9._~%-]+)+$ && /$path/ != */../* && /$path/ != */./* ]] ||
        _installer_fail "Unsupported cache URL: $1"
    [[ $target ]] || target=$(platform_string)
    [[ $target =~ ^(linux|darwin)-(x64|aarch64)$ ]] || _installer_fail "Unsupported cache platform: $target"
    printf '%s/%s/%s\n' "$TOOLSHED_DOWNLOAD_DIR" "$target" "$path"
}

# Make DESTINATION, the version-specific cache path, a verified copy of URL: an existing file is verified (never
# trusted unchecked), a missing one is downloaded through a temporary file and promoted only when it matches EXPECTED.
# With CAPTURE (discovery), a download's .peer and .headers files (`_installer_download`) are moved to CAPTURE.peer and
# CAPTURE.headers once verified; a cached file has none.
download_verified() {
    local url=$1 expected=$2 destination=$3 capture=${4:-} temporary suffix
    _installer_require sha256sum
    [[ $expected =~ ^[0-9a-f]{64}$ ]] || _installer_fail 'Expected a lowercase SHA-256 digest.'
    if [[ -e $destination || -L $destination ]]; then
        [[ -f $destination ]] || _installer_fail "Not a regular file: $destination"
        verify_sha256 "$destination" "$expected"
        return
    fi

    _installer_require curl mkdir dirname mktemp mv rm
    mkdir -p -- "$(dirname -- "$destination")"
    temporary=$(mktemp -d "$(dirname -- "$destination")/.download.XXXXXXXX")
    _installer_temp_dirs+=("$temporary")
    _installer_download "$url" "$temporary/archive" || _installer_fail "Download failed: $url"
    verify_sha256 "$temporary/archive" "$expected"
    if [[ $capture ]]; then
        for suffix in peer headers; do
            [[ ! -f $temporary/archive.$suffix ]] || mv -f -- "$temporary/archive.$suffix" "$capture.$suffix"
        done
    fi
    mv -fT -- "$temporary/archive" "$destination"
}

# Download URL to OUTPUT over HTTPS only. GitHub API requests carry TOOLSHED_GITHUB_TOKEN when it is set (passed to
# curl on stdin, so it never shows in the process list; curl does not forward it across host redirects); a 403 from
# the API, usually its rate limit for unauthenticated clients, gets a hint about it. A 429 (rate limited) is not
# retried: it warns and exits 75 (EX_TEMPFAIL), which discovery reports as skipped rather than failed. With
# `_toolshed_capture_peer=1` (discovery) it also writes OUTPUT.peer: the remote IP, effective URL, then the server's
# certificate chain (curl's %{certs}); and OUTPUT.headers: the final response's headers as JSON (curl's
# %{header_json}, lowercase names with arrays of values). Call directly, not in a subshell, so the exit takes effect.
_installer_download() {
    local url=$1 output=$2 token=${TOOLSHED_GITHUB_TOKEN:-} config='' peer status=0 errors code host
    local -a options=(--fail --location --silent --show-error --proto '=https' --proto-redir '=https'
        --connect-timeout 15 --speed-limit 1024 --speed-time 60)
    _installer_require curl
    if [[ $url == https://api.github.com/* && $token ]]; then
        [[ $token =~ ^[A-Za-z0-9_.-]+$ ]] || _installer_fail 'Invalid TOOLSHED_GITHUB_TOKEN.'
        config="header = \"Authorization: Bearer $token\""
        options+=(--config -)
    fi
    if [[ ${_toolshed_capture_peer:-} == 1 ]]; then
        peer=$(printf '%s\n' "$config" | curl "${options[@]}" \
            --write-out "%{remote_ip}\n%{url_effective}\n%{certs}%output{$output.headers}%{header_json}" \
            "$url" --output "$output" 2> "$output.errors") || status=$?
    else
        printf '%s\n' "$config" | curl "${options[@]}" "$url" --output "$output" 2> "$output.errors" || status=$?
    fi
    errors=$(< "$output.errors")
    rm -f -- "$output.errors"
    if (( status == 0 )); then
        [[ ${_toolshed_capture_peer:-} != 1 ]] || printf '%s\n' "$peer" > "$output.peer"
        return 0
    fi
    rm -f -- "$output.headers"
    [[ -z $errors ]] || printf '%s\n' "$errors" >&2
    [[ $errors =~ returned\ error:\ ([0-9]{3}) ]] && code=${BASH_REMATCH[1]} || code=
    if [[ $code == 429 ]]; then
        host=${url#https://}
        printf 'WARNING: %s is rate limiting (HTTP 429); skipped, try again later.\n' "${host%%/*}" >&2
        exit 75
    fi
    if [[ $code == 403 && $url == https://api.github.com/* ]]; then
        if [[ $token ]]; then
            printf 'GitHub API refused the request (HTTP 403, probably its rate limit); check TOOLSHED_GITHUB_TOKEN.\n' >&2
        else
            printf 'GitHub API refused the request (HTTP 403, probably its rate limit); set TOOLSHED_GITHUB_TOKEN to a GitHub token.\n' >&2
        fi
    fi
    return "$status"
}

# Call directly so the library can clean up the staging directory.
stage_directory() {
    local _stage_path
    local -n _stage_output=$1
    _installer_require mktemp rm
    _stage_path=$(mktemp -d "${2:-${TMPDIR:-/tmp}}/dev-environment.XXXXXXXX")
    _installer_temp_dirs+=("$_stage_path")
    _stage_output=$_stage_path
}

verify_gpg_signature() {
    local data=$1 signature=$2 key=$3 fingerprint=$4 directory actual signer
    local -a gpg_options
    _installer_require gpg awk cat
    stage_directory directory
    # gpg's diagnostics go to gpg.log and are shown only when a step fails.
    gpg_options=(--no-options --no-autostart --homedir "$directory" --batch --quiet)
    actual=$(gpg "${gpg_options[@]}" --with-colons --show-keys "$key" 2>>"$directory/gpg.log" |
        awk -F: '$1 == "fpr" {print $10; exit}') || actual=
    [[ -n $actual ]] || { cat -- "$directory/gpg.log" >&2; _installer_fail 'Cannot read signing key.'; }
    [[ -n $fingerprint && $actual == "$fingerprint" ]] || _installer_fail 'Invalid signing key fingerprint.'
    gpg "${gpg_options[@]}" --import "$key" 2>>"$directory/gpg.log" ||
        { cat -- "$directory/gpg.log" >&2; _installer_fail 'Cannot import signing key.'; }
    # The pinned fingerprint is the trust anchor, so gpg does not warn about an uncertified key.
    gpg "${gpg_options[@]}" --trusted-key "$fingerprint" --status-fd 1 \
        --verify "$signature" "$data" >"$directory/status" 2>>"$directory/gpg.log" ||
        { cat -- "$directory/gpg.log" >&2; _installer_fail "GPG signature verification failed: ${data##*/}"; }
    # A downloaded key file could contain extra keys. Require the pinned signer.
    awk -v expected="$fingerprint" '
        $1 == "[GNUPG:]" && $2 == "VALIDSIG" && ($3 == expected || $NF == expected) { valid = 1 }
        END { exit !valid }
    ' "$directory/status" || _installer_fail "${data##*/} was not signed by the expected key."
    signer=$(awk '$1 == "[GNUPG:]" && $2 == "GOODSIG" { $1 = $2 = $3 = ""; sub(/^ +/, ""); print; exit }' \
        "$directory/status")
    printf 'Verified GPG signature of %s: key %s%s\n' "${data##*/}" "$fingerprint" "${signer:+ ($signer)}" >&2
}

# Resolve the moving release pointer without treating it as trusted metadata.
resolve_latest_version() {
    local _latest_directory _latest_value
    local -n _latest_output=$2
    stage_directory _latest_directory
    _installer_download "$1" "$_latest_directory/latest"
    _latest_value=$(cat -- "$_latest_directory/latest")
    version_valid "$_latest_value" || _installer_fail 'Invalid latest release version.'
    _latest_output=$_latest_value
}

# Cache only authenticated metadata, and reverify it whenever it is reused.
download_signed_manifest() {
    local url=$1 key_url=$2 fingerprint=$3 destination=$4 directory
    _installer_require mkdir dirname mv
    if [[ -e $destination || -L $destination ]]; then
        verify_gpg_signature "$destination/manifest.json" "$destination/manifest.json.sig" \
            "$destination/key.asc" "$fingerprint"
        return
    fi
    mkdir -p -- "$(dirname -- "$destination")"
    stage_directory directory "$(dirname -- "$destination")"
    _installer_download "$url" "$directory/manifest.json"
    _installer_download "$url.sig" "$directory/manifest.json.sig"
    _installer_download "$key_url" "$directory/key.asc"
    verify_gpg_signature "$directory/manifest.json" "$directory/manifest.json.sig" "$directory/key.asc" "$fingerprint"
    mv -T -- "$directory" "$destination"
}

# Read a checksum only after authenticating the manifest with its pinned key.
manifest_checksum() {
    local checksum
    _installer_require jq
    [[ $(jq -r .version "$1") == "$2" ]] ||
        _installer_fail 'Signed manifest version does not match the requested release.'
    checksum=$(jq -r --arg p "$3" '.platforms[$p].checksum // ""' "$1")
    [[ $checksum =~ ^[0-9a-f]{64}$ ]] || _installer_fail 'Invalid SHA-256 in signed manifest.'
    printf '%s\n' "$checksum"
}

stage_executable() {
    local _stage_source=$1 _stage_directory
    local -n _stage_binary=$2
    _installer_require install
    stage_directory _stage_directory
    install -m 755 -- "$_stage_source" "$_stage_directory/binary"
    _stage_binary=$_stage_directory/binary
}

# Extract only the requested member; return its staged path in OUTPUT_VARIABLE.
# Call directly, not in a subshell, so cleanup tracks the staging directory.
extract_zip_member() {
    local _extract_archive=$1 _extract_member=$2 _extract_directory
    local -n _extract_output=$3
    _installer_require unzip mktemp chmod rm
    _extract_directory=$(mktemp -d "${TMPDIR:-/tmp}/dev-environment.XXXXXXXX")
    _installer_temp_dirs+=("$_extract_directory")
    unzip -p "$_extract_archive" "$_extract_member" >"$_extract_directory/binary" ||
        _installer_fail "Cannot extract $_extract_member from $_extract_archive"
    [[ -s $_extract_directory/binary ]] || _installer_fail 'Extracted executable is empty.'
    chmod 755 -- "$_extract_directory/binary"
    _extract_output=$_extract_directory/binary
}

# Extract one tar member into a staged executable; return its path in OUTPUT_VARIABLE. Call directly.
extract_tar_member() {
    local _tar_archive=$1 _tar_member=$2 _tar_directory
    local -n _tar_output=$3
    _installer_require tar chmod
    stage_directory _tar_directory
    tar -xOzf "$_tar_archive" "$_tar_member" > "$_tar_directory/binary" ||
        _installer_fail "Cannot extract $_tar_member from $_tar_archive"
    [[ -s $_tar_directory/binary ]] || _installer_fail 'Extracted executable is empty.'
    chmod 755 -- "$_tar_directory/binary"
    _tar_output=$_tar_directory/binary
}

verify_version() {
    local actual
    actual=$("$1" --version) || _installer_fail "Cannot execute staged binary: $1"
    [[ $actual == "$2" ]] || _installer_fail "Expected version $2, got $actual."
}

# Install verified executable SOURCE as NAME into TOOLSHED_EXEC_DIR, replacing it atomically, and link it from
# TOOLSHED_BIN_DIR (link_binary).
install_binary() {
    local source=$1 name=$2 temporary
    _installer_require mkdir mktemp install mv rm
    [[ -n $name && $name != */* && $name != . && $name != .. ]] || _installer_fail 'Invalid executable name.'
    mkdir -p -- "$TOOLSHED_EXEC_DIR"
    [[ ! -d $TOOLSHED_EXEC_DIR/$name ]] || _installer_fail "Destination is a directory: $TOOLSHED_EXEC_DIR/$name"
    temporary=$(mktemp -d "$TOOLSHED_EXEC_DIR/.install.XXXXXXXX")
    _installer_temp_dirs+=("$temporary")
    install -m 755 -- "$source" "$temporary/binary"
    mv -fT -- "$temporary/binary" "$TOOLSHED_EXEC_DIR/$name"
    link_binary "$name"
}

# Link executable NAME of TOOLSHED_EXEC_DIR from TOOLSHED_BIN_DIR; this also replaces a file an older Toolshed wrote
# there directly, and repairs a missing link.
link_binary() {
    install_symlink "$TOOLSHED_EXEC_DIR/$1" "$1"
}

install_symlink() {
    local target=$1 name=$2 temporary
    _installer_require readlink
    if [[ -L $TOOLSHED_BIN_DIR/$name && $(readlink -- "$TOOLSHED_BIN_DIR/$name") == "$target" ]]; then
        return
    fi
    _installer_require mkdir mktemp ln mv rm
    [[ -n $name && $name != */* && $name != . && $name != .. ]] || _installer_fail 'Invalid symlink name.'
    mkdir -p -- "$TOOLSHED_BIN_DIR"
    [[ ! -d $TOOLSHED_BIN_DIR/$name ]] || _installer_fail "Destination is a directory: $TOOLSHED_BIN_DIR/$name"
    temporary=$(mktemp -d "$TOOLSHED_BIN_DIR/.link.XXXXXXXX")
    _installer_temp_dirs+=("$temporary")
    ln -s -- "$target" "$temporary/link"
    mv -fT -- "$temporary/link" "$TOOLSHED_BIN_DIR/$name"
}

# Print TEXT as a JSON string literal; fail on control characters, which settings never need.
json_string() {
    local text=$1
    [[ $text != *[[:cntrl:]]* ]] || return 1
    text=${text//\\/\\\\}
    printf '"%s"\n' "${text//\"/\\\"}"
}

# Set env.KEY to VALUE in the JSON settings file PATH, preserving other settings and permissions; replace the file
# atomically. A new file is written without jq, so installs need jq only to edit an existing file.
set_json_env() {
    local path=$1 key=$2 value=$3 directory temporary json_key json_value
    _installer_require mkdir dirname
    directory=$(dirname -- "$path")
    mkdir -p -- "$directory"
    stage_directory temporary "$directory"
    if [[ -e $path ]]; then
        _installer_require jq
        jq --arg k "$key" --arg v "$value" '.env[$k] = $v' "$path" > "$temporary/settings.json"
        chmod --reference="$path" -- "$temporary/settings.json"
    else
        json_key=$(json_string "$key") && json_value=$(json_string "$value") &&
            printf '{\n  "env": {\n    %s: %s\n  }\n}\n' "$json_key" "$json_value" > "$temporary/settings.json"
        chmod 600 -- "$temporary/settings.json"
    fi || _installer_fail "Cannot update $path."
    mv -f -- "$temporary/settings.json" "$path"
}

# Succeed if JDK_HOME holds a JDK of recorded VERSION (compared in the form JEP 322 prints it).
java_is_installed() {
    local jdk_home=$1 expected output
    expected=$(jdk_display_version "$2")
    [[ -x $jdk_home/bin/java && -x $jdk_home/bin/javac ]] || return 1
    output=$("$jdk_home/bin/java" --version) || return 1
    [[ $output == "java $expected "* || $output == "openjdk $expected "* ]] || return 1
    output=$("$jdk_home/bin/javac" -version) || return 1
    [[ $output == "javac $expected" ]]
}

# Succeed if JDK_HOME holds a Java 8 JDK of VERSION 8.0.UPDATE. Java 8 has no --version; `-version` reports
# 1.8.0_UPDATE on stderr, so option variables that make the JVM print extra lines are removed.
java8_is_installed() {
    local jdk_home=$1 expected output
    local -a clean=(env -u JAVA_TOOL_OPTIONS -u _JAVA_OPTIONS -u JDK_JAVA_OPTIONS)
    [[ $2 =~ ^8\.0\.([0-9]+)$ ]] || return 1
    expected=1.8.0_${BASH_REMATCH[1]}
    [[ -x $jdk_home/bin/java && -x $jdk_home/bin/javac ]] || return 1
    output=$("${clean[@]}" "$jdk_home/bin/java" -version 2>&1) || return 1
    [[ ${output%%$'\n'*} == "openjdk version \"$expected\"" ]] || return 1
    output=$("${clean[@]}" "$jdk_home/bin/javac" -version 2>&1) || return 1
    [[ $output == "javac $expected" ]]
}

# Print the file name of the HotSpot disassembler plugin for the host: hsdis-amd64.so or hsdis-aarch64.so.
hsdis_library() {
    case $(platform_string) in
        linux-x64) echo hsdis-amd64.so ;;
        linux-aarch64) echo hsdis-aarch64.so ;;
        *) return 1 ;;
    esac
}

# Link hsdis VERSION (default: the installed one) into JDK_HOME/lib, where HotSpot finds it for -XX:+PrintAssembly.
# Does nothing without that hsdis or JDK. Only a missing link or Toolshed's own link into $TOOLSHED_OPT_DIR/hsdis is
# replaced; another file or link is kept with a warning.
link_hsdis() {
    local jdk_home=$1 version=${2:-} library target link temporary current
    [[ $version ]] || version=$(installed_record hsdis)
    library=$(hsdis_library) || return 0
    target=$TOOLSHED_OPT_DIR/hsdis/$version/$library
    [[ $version && -f $target && -d $jdk_home/lib ]] || return 0
    link=$jdk_home/lib/$library
    if [[ -L $link ]]; then
        current=$(readlink -- "$link")
        [[ $current != "$target" ]] || return 0
        if [[ $current != "$TOOLSHED_OPT_DIR/hsdis/"* ]]; then
            printf 'hsdis: kept %s, which links to %s\n' "$link" "$current" >&2
            return 0
        fi
    elif [[ -e $link ]]; then
        printf 'hsdis: kept %s, which Toolshed did not install\n' "$link" >&2
        return 0
    fi
    _installer_require ln mktemp mv rmdir
    temporary=$(mktemp -d "$jdk_home/lib/.hsdis.XXXXXXXX") || _installer_fail "Cannot link hsdis into $jdk_home."
    _installer_temp_dirs+=("$temporary")
    ln -s -- "$target" "$temporary/link" && mv -fT -- "$temporary/link" "$link" && rmdir -- "$temporary" ||
        _installer_fail "Cannot link hsdis into $jdk_home."
    printf 'hsdis: linked into %s\n' "$jdk_home"
}

# Link hsdis VERSION into every installed JDK of the lines that use it (java25).
link_hsdis_into_jdks() {
    local version=$1 jdk_home
    for jdk_home in "$TOOLSHED_OPT_DIR"/java25/*; do
        [[ ! -d $jdk_home || -L $jdk_home ]] || link_hsdis "$jdk_home" "$version"
    done
}

maven_is_installed() {
    local home=$1 expected=$2 output
    [[ -x $home/bin/mvn ]] || return 1
    output=$("$home/bin/mvn" --version) || return 1
    [[ $output == *"Apache Maven $expected"* ]]
}
