kind=opt
category='Profiling and load testing'
description='Profile CPU usage, allocations, and lock contention in JVM applications.'
tags='jvm profiling'
repo=async-profiler/async-profiler
tag=v
asset='async-profiler-{version}-{platform}.tar.gz'
root='async-profiler-{version}-{platform}'
links='bin/asprof bin/jfrconv'
executable=asprof
platforms='linux-x64 linux-aarch64'
platform_names='linux-aarch64=linux-arm64'
version_scheme=major-minor
license=apache-2.0

# Releases are numbered 4.6 or 4.2.1. asprof finds lib/libasyncProfiler.so through its resolved path, so the
# package stays together in opt; the agent library for -agentpath is <opt>/async-profiler/<version>/lib.
tool_validate() {
    local directory=$1 version=$2 output
    [[ -x $directory/bin/asprof && -x $directory/bin/jfrconv && -f $directory/lib/libasyncProfiler.so ]] || return 1
    output=$("$directory/bin/asprof" --version) || return 1
    [[ $output == "Async-profiler $version built on "* ]] || return 1
    output=$("$directory/bin/jfrconv" --version) || return 1
    [[ $output == "JFR converter $version built on "* ]]
}
