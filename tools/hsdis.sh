kind=opt
category='Profiling and load testing'
description='Show the machine code the JIT compiles with -XX:+PrintAssembly, using the HotSpot disassembler plugin for Java 25.'
tags='jvm profiling disassembler'
url='https://chriswhocodes.com/hsdis/hsdis-{platform}.so'
archive=binary
member='hsdis-{platform}.so'
root=.
cache=versioned
platforms='linux-x64 linux-aarch64'
platform_names='linux-x64=amd64 linux-aarch64=aarch64'
detect=dirs
version_scheme=date
license=gpl-3.0+upl-1.0

# OpenJDK publishes no hsdis builds. These are Chris Newland's (JITWatch) builds of OpenJDK 17's hsdis with GNU
# binutils; the plugin interface is unchanged, so JDK 25 loads them. Each file is served at the same URL for every
# build, so the version is the day of its Last-Modified header, the cache is per version (cache=versioned) and a
# replaced file fails verification until it is discovered as a new version.
# Installing links the plugin into each installed java25 (`link_hsdis_into_jdks`), and java25 installs link it too, as
# <jdk>/lib/hsdis-<arch>.so, where HotSpot looks for it.

tool_validate() {
    local file
    file=$1/$(hsdis_library) || return 1
    [[ -f $file && ! -L $file ]] || return 1
    [[ $(head -c 4 -- "$file") == $'\x7fELF' ]] || return 1
    grep -q decode_instructions_virtual -- "$file"
}

tool_after_install() {
    link_hsdis_into_jdks "$1"
}

# The version is the common Last-Modified day of the platforms' files; the digests are the ones the page lists.
tool_latest() {
    local staging=$1 page=https://chriswhocodes.com/hsdis/ platform name modified day checksum
    local -a days=()
    _installer_download "$page" "$staging/hsdis.html"
    for platform in ${tool[platforms]}; do
        name=$(tool_expand "${tool[member]}" '' "$platform")
        modified=$(curl --fail --silent --show-error --head --location --proto '=https' --proto-redir '=https' \
            --connect-timeout 15 -- "$(tool_expand "${tool[url]}" '' "$platform")" |
            sed -n 's/^last-modified:[[:space:]]*\(.*[^[:space:]]\)[[:space:]]*$/\1/Ip' | tail -n 1) ||
            _installer_fail "Cannot read the date of $name."
        [[ $modified ]] && day=$(date -u -d "$modified" +%Y.%m.%d 2> /dev/null) && version_valid "$day" ||
            _installer_fail "Invalid date of $name: $modified"
        days+=("$day")
        checksum=$(grep -F ">$name</a>" "$staging/hsdis.html" | grep -oE '\b[0-9a-f]{64}\b' | tail -n 1)
        [[ $checksum =~ ^[0-9a-f]{64}$ ]] || _installer_fail "The hsdis page lists no SHA-256 for $name."
        discovered[$platform]=$checksum
        discovered_checksum_url[$platform]=$page
        discovered_checksum_peer[$platform]=$staging/hsdis.html.peer
    done
    (( $(printf '%s\n' "${days[@]}" | sort -u | wc -l) == 1 )) ||
        _installer_fail "hsdis builds differ in date (${days[*]}); retry when the publisher has replaced all of them."
    version=${days[0]}
}

# The UPL of OpenJDK's hsdis source (as of JDK 17 GA), then the GPL 3.0 of the binutils linked into it.
tool_license() {
    local text=$2
    _installer_download 'https://raw.githubusercontent.com/openjdk/jdk17/jdk-17%2B35/src/utils/hsdis/hsdis.c' "$text.c"
    _installer_download https://www.gnu.org/licenses/gpl-3.0.txt "$text.gpl"
    {
        sed -n '2,/^ \*\//{/^ \*\//d;s/^ \* \{0,1\}//;p}' "$text.c"
        printf '\n'
        cat -- "$text.gpl"
    } > "$text" || _installer_fail 'Cannot write the hsdis license.'
    grep -q 'Universal Permissive License (UPL), Version 1.0' "$text" &&
        grep -q 'GNU GENERAL PUBLIC LICENSE' "$text" && grep -q 'Version 3, 29 June 2007' "$text" ||
        _installer_fail 'Unexpected hsdis license texts.'
}
