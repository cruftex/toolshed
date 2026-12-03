kind=bin
category='Profiling and load testing'
description='Generate HTTP traffic using Linux io_uring to benchmark HTTP/1.1, HTTP/2, and HTTP/3 servers.'
tags='http load-testing'
repo=hatoo/shb
tag=v
asset='shb-{platform}'
archive=binary
platforms='linux-x64 linux-aarch64'
platform_names='linux-x64=linux-amd64 linux-aarch64=linux-arm64'
detect=digest
license=mit

# shb is an io_uring load generator; upstream publishes statically linked (musl) executables. It has no version flag
# (detect=digest identifies the installed version by its recorded digest); its help output proves it runs (needs no
# io_uring).
tool_validate() {
    "$1" --help >/dev/null
}

# shb's io_uring use needs Linux 6.0 or newer. Only warn: the executable is valid and may be used on another host.
tool_after_install() {
    local release
    release=$(uname -r)
    [[ $release =~ ^([0-9]+)\. ]] || return 0
    (( BASH_REMATCH[1] >= 6 )) || printf 'WARNING: shb needs Linux 6.0 or newer; this kernel is %s.\n' "$release" >&2
}
