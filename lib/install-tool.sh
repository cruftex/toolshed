#!/usr/bin/env bash
# Usage: lib/install-tool.sh [--force-update] [--default] [--as-of TIME] TOOL[@VERSION] — install VERSION, or the default recorded
# release (TOOLSHED_OVERRIDE_TOOL_VERSION, else as of TIME) of tools/TOOL.sh; --force-update replaces another version.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/install.sh"
source "$_installer_library_dir/tool.sh"
source "$_installer_library_dir/toolshed.sh"
toolshed_init
install_options "$@"
(( ${#install_args[@]} )) || _installer_fail 'Usage: install-tool.sh [--force-update] [--default] [--as-of TIME] [--delay-days DAYS] TOOL[@VERSION]'
# `toolshed` warns once after all its installs; a nested install (TOOLSHED_INSTALL_PARENT) leaves it to its parent.
# Read before install_tool, which exports TOOLSHED_INSTALL_PARENT for the tools it starts.
path_checked=${TOOLSHED_PATH_CHECKED:-${TOOLSHED_INSTALL_PARENT:-}}
install_tool "${install_args[@]}"
[[ $path_checked ]] || warn_if_bin_dir_not_on_path
