kind=opt
category='Languages and runtimes'
description='Run JavaScript build tools that still need Node.js 16, the final release of its line.'
tags='javascript runtime'
url='https://nodejs.org/dist/v{version}/node-v{version}-{platform}.tar.gz'
platforms='linux-x64 linux-aarch64'
platform_names='linux-aarch64=linux-arm64'
root='node-v{version}-{platform}'
version_prefix=16.
discover_version=yes
links=bin/node=node16
default_links='bin/node bin/npm bin/npx'
license=mit+third-party

tool_validate() {
    local home=$1 version=$2 output
    [[ -x $home/bin/node && -e $home/bin/npm && -e $home/bin/npx ]] || return 1
    output=$("$home/bin/node" --version) || return 1
    [[ $output == "v$version" ]]
}

tool_latest() {
    node_latest 16 "$1"
}

tool_license() {
    node_license "$@"
}
