kind=bin
category='Kubernetes development and operations'
description='Inspect cluster resources, apply manifests, and troubleshoot workloads from the command line.'
tags='kubernetes cluster-management'
repo=kubernetes/kubernetes
tag=v
url='https://dl.k8s.io/release/v{version}/bin/{platform}/kubectl'
platforms='linux-x64 linux-aarch64'
platform_names='linux-x64=linux/amd64 linux-aarch64=linux/arm64'
archive=binary
checksum=suffix:.sha256
version_args='version --client'
version_match='Client Version: v{version}*'
license=apache-2.0
