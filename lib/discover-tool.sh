#!/usr/bin/env bash
# Usage: lib/discover-tool.sh [--into-checkout] TOOL[@VERSION] — find, verify and record the latest release of
# tools/TOOL.sh, or the given VERSION for tools with discover_version=yes; prints its version. Records go to
# TOOLSHED_METADATA_DIR (see env), or with --into-checkout into the checkout's metadata.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/update.sh"
if [[ ${1:-} == --into-checkout ]]; then
    export TOOLSHED_METADATA_DIR=$(cd -- "$_installer_library_dir/.." && pwd)/metadata
    shift
fi
discovery_init
(( $# == 1 )) || _installer_fail 'Usage: discover-tool.sh [--into-checkout] TOOL[@VERSION]'
[[ $1 != *@* ]] || export TOOLSHED_DISCOVER_VERSION=${1#*@}
discover_tool "${1%%@*}"
