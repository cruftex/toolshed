#!/usr/bin/env bash
# Usage: lib/install-tool.sh [--force-update] [--as-of TIME] TOOL[@VERSION] — install VERSION, or the default recorded
# release (TOOLSHED_OVERRIDE_TOOL_VERSION, else as of TIME) of tools/TOOL.sh; --force-update replaces another version.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/install.sh"
source "$_installer_library_dir/tool.sh"
source "$_installer_library_dir/toolshed.sh"
toolshed_init
install_options "$@"
(( ${#install_args[@]} )) || _installer_fail 'Usage: install-tool.sh [--force-update] [--as-of TIME] [--delay-days DAYS] TOOL[@VERSION]'
install_tool "${install_args[@]}"
