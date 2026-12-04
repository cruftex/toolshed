kind=bin
category='Kubernetes development and operations'
description='Package, install, and upgrade Kubernetes applications using charts.'
tags='kubernetes deployment'
repo=helm/helm
tag=v
url='https://get.helm.sh/helm-v{version}-{platform}.tar.gz'
platforms='linux-x64 linux-aarch64'
platform_names='linux-x64=linux-amd64 linux-aarch64=linux-arm64'
member='{platform}/helm'
checksum=sha256sum:.sha256sum
version_args='version --short'
version_match='v{version}*'
license=apache-2.0
