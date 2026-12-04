kind=bin
category='Kubernetes development and operations'
description='Manage local API server and etcd binaries for Kubernetes controller integration tests.'
tags='kubernetes testing'
repo=kubernetes-sigs/controller-runtime
tag=v
asset='setup-envtest-{platform}'
platforms='linux-x64 linux-aarch64'
platform_names='linux-x64=linux-amd64 linux-aarch64=linux-arm64'
archive=binary
detect=digest
license=apache-2.0

# setup-envtest has no version command; listing installed assets proves it runs.
tool_validate() {
    local binary=$1 staging
    stage_directory staging
    "$binary" list -i --bin-dir "$staging" >/dev/null
}
