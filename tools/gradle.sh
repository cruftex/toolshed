kind=opt
category='Build and code quality'
description='Build JVM projects with Gradle (needs a Java installation to run).'
tags='jvm build'
repo=gradle/gradle
url='https://services.gradle.org/distributions/gradle-{version}-bin.zip'
platforms='linux-x64 linux-aarch64'
checksum=suffix:.sha256
archive=zip
root='gradle-{version}'
links=bin/gradle
# Gradle numbers releases 9.9 or 9.9.3.
version_scheme=major-minor
license=apache-2.0

# Checked without running Gradle, which needs a JVM and writes to ~/.gradle: the launcher of this version is there.
tool_validate() {
    [[ -x $1/bin/gradle && -f $1/lib/gradle-launcher-$2.jar ]]
}

# The current release from services.gradle.org (GitHub's "latest" can be a backport to an older line); the
# checksum then comes from the published .sha256 next to the download.
tool_latest() {
    local staging=$1 url checksum_url
    _installer_download https://services.gradle.org/versions/current "$staging/current.json"
    _installer_require jq
    read -r version url checksum_url < <(jq -r 'select(.current and (.snapshot | not) and (.nightly | not)
        and (.broken | not)) | [.version, .downloadUrl, .checksumUrl] | join(" ")' "$staging/current.json") || true
    version_valid "${version:-}" && [[ $url == "$(tool_url "$version" linux-x64)" && $checksum_url == "$url.sha256" ]] ||
        _installer_fail 'Invalid Gradle release metadata.'
}

tool_license() {
    _installer_require unzip
    unzip -p -- "$3" "gradle-$1/LICENSE" > "$2" || _installer_fail 'Cannot extract the Gradle license.'
}
