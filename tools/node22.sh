kind=opt
category='Languages and runtimes'
description='Run server-side JavaScript and command-line tools with the Node.js 22 LTS line.'
tags='javascript runtime'
url='https://nodejs.org/dist/v{version}/node-v{version}-linux-x64.tar.gz'
root='node-v{version}-linux-x64'
version_prefix=22.
discover_version=yes
links=bin/node=node22
default_links='bin/node bin/npm bin/npx'
license=mit+third-party

tool_validate() {
    local home=$1 version=$2 output
    [[ -x $home/bin/node && -e $home/bin/npm && -e $home/bin/npx ]] || return 1
    output=$("$home/bin/node" --version) || return 1
    [[ $output == "v$version" ]]
}

tool_latest() {
    node_latest 22 "$1"
}

tool_license() {
    node_license "$@"
}
