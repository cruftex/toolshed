#!/usr/bin/env bash
# Usage: lib/discover-tool.sh TOOL[@VERSION] — find, verify and record the latest release of tools/TOOL.sh, or the
# given VERSION for tools with discover_version=yes; prints its version.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/update.sh"
discovery_init
(( $# == 1 )) || _installer_fail 'Usage: discover-tool.sh TOOL[@VERSION]'
[[ $1 != *@* ]] || export TOOLSHED_DISCOVER_VERSION=${1#*@}
discover_tool "${1%%@*}"
