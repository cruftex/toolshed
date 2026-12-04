kind=bin
category='Kubernetes development and operations'
description='Initialize and upgrade Cluster API providers in a Kubernetes management cluster.'
tags='kubernetes cluster-management'
repo=kubernetes-sigs/cluster-api
tag=v
asset='clusterctl-{platform}'
platforms='linux-x64 linux-aarch64'
platform_names='linux-x64=linux-amd64 linux-aarch64=linux-arm64'
archive=binary
version_args='version -o short'
version_env=CLUSTERCTL_DISABLE_VERSIONCHECK=true
version_match='v{version}*'
license=apache-2.0
