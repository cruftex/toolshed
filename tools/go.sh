kind=opt
category='Languages and runtimes'
description='Build, test, and format Go programs with the Go toolchain.'
tags='go compiler'
repo=golang/go
tag=go
url='https://go.dev/dl/go{version}.{platform}.tar.gz'
platforms='linux-x64 linux-aarch64'
platform_names='linux-x64=linux-amd64 linux-aarch64=linux-arm64'
root=go
links='bin/go bin/gofmt'
version_args=version
version_env=GOTOOLCHAIN=local
license=bsd-3-clause

# Keep the installed toolchain from downloading other toolchains.
tool_prepare() {
    _installer_require sed grep
    grep -qx "GOTOOLCHAIN=auto" "$1/go.env" || _installer_fail 'Unexpected Go toolchain configuration.'
    sed -i 's/^GOTOOLCHAIN=auto$/GOTOOLCHAIN=local/' "$1/go.env"
}

tool_validate() {
    local directory=$1 version=$2 output
    [[ -x $directory/bin/go && -x $directory/bin/gofmt ]] || return 1
    output=$(GOTOOLCHAIN=local GOROOT="$directory" "$directory/bin/go" version) || return 1
    [[ $output == "go version go$version "* ]] || return 1
    output=$(printf 'package p\n' | "$directory/bin/gofmt") || return 1
    [[ $output == 'package p' ]]
}

tool_latest() {
    local staging=$1 platform file
    _installer_download 'https://go.dev/dl/?mode=json' "$staging/releases.json"
    _installer_require jq
    version=$(jq -r 'first(.[] | select(.stable and (.version | test("^go[0-9]+\\.[0-9]+\\.[0-9]+$")))) | .version | ltrimstr("go")' \
        "$staging/releases.json") || true
    [[ ${version:-} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || _installer_fail 'Invalid Go release metadata.'
    for platform in ${tool[platforms]}; do
        file=$(tool_url "$version" "$platform")
        file=${file##*/}
        discovered[$platform]=$(jq -r --arg v "go$version" --arg file "$file" '[.[] | select(.version == $v) | .files[]
            | select(.filename == $file and .kind == "archive") | .sha256] | if length == 1 then .[0] else "" end' \
            "$staging/releases.json") || true
        [[ ${discovered[$platform]} =~ ^[0-9a-f]{64}$ ]] || _installer_fail "Invalid Go release metadata for $file."
    done
    provenance_url='https://go.dev/dl/?mode=json'
    provenance_peer="$staging/releases.json.peer"
}
