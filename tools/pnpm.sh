kind=opt
category='Languages and runtimes'
description='Install JavaScript dependencies quickly and disk-efficiently with pnpm.'
tags='javascript package-manager'
repo=pnpm/pnpm
tag=v
asset='pnpm-{platform}.tar.gz'
platforms='linux-x64 linux-aarch64'
platform_names='linux-aarch64=linux-arm64'
# The standalone pnpm executable (with Node.js built in) needs the dist/ directory next to it.
root=.
links=pnpm
license=mit

tool_validate() {
    [[ $("$1/pnpm" --version 2>&1) == "$2" ]]
}
