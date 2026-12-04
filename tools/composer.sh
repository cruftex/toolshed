kind=bin
category='Build and code quality'
description='Install and update the dependencies of PHP projects with Composer 2.'
tags='php dependencies'
repo=composer/composer
tag=''
url='https://getcomposer.org/download/{version}/composer.phar'
platforms='linux-x64 linux-aarch64'
archive=binary
checksum=sha256sum:.sha256sum
discover_version=yes
license=mit
detect=digest
key_url=https://keys.openpgp.org/vks/v1/by-fingerprint/161DFBE342889F01DDAC4E61CBB3D576F2A0946F
fingerprint=161DFBE342889F01DDAC4E61CBB3D576F2A0946F

# Discovery: the newest maintained Composer 2 release from getcomposer.org's channel list (not the 2.2 LTS), or
# the requested version. The phar must carry the Packagist release signature and match the published .sha256sum;
# the generic flow then caches and validates it.
tool_latest() {
    local staging=$1 url actual
    version=$(requested_discovery_version) || exit
    if [[ -z $version ]]; then
        _installer_download https://getcomposer.org/versions "$staging/versions.json"
        version=$(jq -r '[."2"[] | select(.lts == false) | .version] | if length == 1 then .[0] else "" end' \
            "$staging/versions.json")
        version_valid "$version" || _installer_fail "Invalid Composer release in the channel list: $version"
    fi
    url=$(tool_url "$version" linux-x64)
    _installer_download "$url" "$staging/composer.phar"
    _installer_download "$url.asc" "$staging/composer.phar.asc"
    _installer_download "${tool[key_url]}" "$staging/key.asc"
    verify_gpg_signature "$staging/composer.phar" "$staging/composer.phar.asc" "$staging/key.asc" "${tool[fingerprint]}"
    publisher_checksum "$url" "$staging"
    actual=$(sha256sum < "$staging/composer.phar")
    [[ ${actual%% *} == "$checksum" ]] || _installer_fail 'The signed Composer phar does not match its published SHA-256.'
    discovered_everywhere "$checksum"
}

# Run the phar with PHP when it is available; otherwise (a discovery host without PHP) check its PHP entry point and
# the version it declares. Its SHA-256 has been verified before.
tool_validate() {
    local phar=$1 version=$2 output
    if command -v php > /dev/null; then
        output=$(php "$phar" --version --no-ansi 2> /dev/null) || return 1
        [[ $output == "Composer version $version "* ]]
    else
        [[ $(head -n 1 -- "$phar") == '#!/usr/bin/env php' ]] && grep -aqF "const VERSION = '$version';" -- "$phar"
    fi
}
