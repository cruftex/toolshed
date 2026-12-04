kind=opt
category='Languages and runtimes'
description='Manage Python versions, virtual environments and packages with Astral’s uv.'
tags='python package-manager'
repo=astral-sh/uv
tag=''
asset='uv-{platform}.tar.gz'
platforms='linux-x64 linux-aarch64'
platform_names='linux-x64=x86_64-unknown-linux-gnu linux-aarch64=aarch64-unknown-linux-gnu'
root='uv-{platform}'
links='uv uvx'
license=apache-2.0-or-mit

tool_validate() {
    local output
    [[ -x $1/uvx ]] || return 1
    output=$("$1/uv" --version 2>&1) || return 1
    [[ $output == "uv $2"* ]]
}

# uv is dual-licensed: record both texts as one license.
tool_license() {
    local version=$1 output=$2 name
    : > "$output"
    for name in LICENSE-APACHE LICENSE-MIT; do
        _installer_download "https://raw.githubusercontent.com/astral-sh/uv/$version/$name" "$output.part" ||
            _installer_fail "Cannot download the uv $name."
        cat -- "$output.part" >> "$output"
    done
    rm -f -- "$output.part"
}
