kind=opt
category='Languages and runtimes'
description='Build and run applications targeting Java 8 with the Eclipse Temurin JDK.'
tags='jvm compiler'
repo=adoptium/temurin8-binaries
url=recorded
platforms='linux-x64 linux-aarch64'
root='*'
detect=dirs
version_prefix=8.0.
license=gpl-2.0-classpath

# Versions are recorded as 8.0.UPDATE (Adoptium's semver). Archive names also carry a build number, so the download
# URL is recorded with the checksum. No entry points are linked, so Java 25's links stay.

tool_validate() {
    java8_is_installed "$1" "$2"
}

tool_latest() {
    local staging=$1 platform semver package link checksum update build first=''
    _installer_require jq
    for platform in ${tool[platforms]}; do
        adoptium_release 8 "$platform" "$staging"
        read -r semver package link checksum < <(jq -r --arg arch "$adoptium_arch" '[.[] | .binary as $b
            | select($b.image_type == "jdk" and $b.os == "linux" and $b.architecture == $arch and $b.heap_size == "normal")]
            | if length == 1 then .[0] else error("ambiguous") end
            | "\(.version.semver) \(.binary.package.name) \(.binary.package.link) \(.binary.package.checksum)"' "$adoptium_json") || true
        [[ ${semver:-} =~ ^(8\.0\.([0-9]+))\+([0-9]+)(\.[0-9]+)*(\.LTS)?$ ]] || _installer_fail 'Cannot identify Temurin Java 8 release.'
        version=${BASH_REMATCH[1]}
        update=${BASH_REMATCH[2]}
        printf -v build '%02d' "$((10#${BASH_REMATCH[3]}))"
        [[ $package == "OpenJDK8U-jdk_${adoptium_arch}_linux_hotspot_8u${update}b$build.tar.gz" &&
            $link == "https://github.com/adoptium/temurin8-binaries/releases/download/jdk8u$update-b$build/$package" &&
            $checksum =~ ^[0-9a-f]{64}$ ]] || _installer_fail 'Invalid Temurin release metadata.'
        [[ -z $first || $first == "$version+$build" ]] ||
            _installer_fail "Temurin Java 8 releases differ between platforms: $first and $version+$build."
        first=$version+$build
        discovered[$platform]=$checksum
        discovered_url[$platform]=$link
    done
}

tool_license() {
    local root
    root=$(tar -tzf "$3" 2> /dev/null | head -n 1) || true
    root=${root%%/*}
    [[ $root =~ ^jdk8u[0-9]+-b[0-9]{2}$ ]] || _installer_fail 'Unexpected Java archive layout.'
    tar -xzOf "$3" "$root/LICENSE" > "$2" || _installer_fail 'Cannot extract Java license.'
}
