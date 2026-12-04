# Installation directories. Each value is a default: an exported, non-empty TOOLSHED_* variable overrides it.
# As root (effective UID 0) installs are system-wide; otherwise they go under $HOME.
# Toolshed keeps what it installs in TOOLSHED_HOME: single executables in TOOLSHED_EXEC_DIR, packages in
# TOOLSHED_OPT_DIR/<tool>/<version>. TOOLSHED_BIN_DIR, the directory on PATH, only gets links to them, so a command
# there is Toolshed's exactly when it links into TOOLSHED_HOME.

# User configuration: plain assignments such as TOOLSHED_HOME=/data/toolshed in ~/.config/toolshed/env.sh
# ($XDG_CONFIG_HOME/toolshed/env.sh). TOOLSHED_CONFIG names another file; set but empty, none is read.
# Exported, non-empty TOOLSHED_* variables still win over the file; its values replace the defaults below.
_toolshed_config=${TOOLSHED_CONFIG-${XDG_CONFIG_HOME:-$HOME/.config}/toolshed/env.sh}
if [[ -n $_toolshed_config && -f $_toolshed_config ]]; then
    _toolshed_exported=
    for _toolshed_name in "${!TOOLSHED_@}"; do
        if [[ ${!_toolshed_name@a} == *x* && -n ${!_toolshed_name} ]]; then
            _toolshed_exported+="export $_toolshed_name=${!_toolshed_name@Q}"$'\n'
        fi
    done
    source "$_toolshed_config"
    eval "$_toolshed_exported"
fi
unset _toolshed_config _toolshed_exported _toolshed_name

if [[ ${EUID:-$(id -u)} == 0 ]]; then
    TOOLSHED_DOWNLOAD_DIR=${TOOLSHED_DOWNLOAD_DIR:-/var/cache/toolshed/downloads}
    TOOLSHED_BIN_DIR=${TOOLSHED_BIN_DIR:-/usr/local/bin}
    TOOLSHED_HOME=${TOOLSHED_HOME:-/usr/local/toolshed}
    TOOLSHED_STATE_DIR=${TOOLSHED_STATE_DIR:-/var/lib/toolshed}
    _toolshed_legacy_opt=/opt
fi

TOOLSHED_DOWNLOAD_DIR=${TOOLSHED_DOWNLOAD_DIR:-$HOME/.cache/toolshed/downloads}
TOOLSHED_BIN_DIR=${TOOLSHED_BIN_DIR:-$HOME/.local/bin}
TOOLSHED_HOME=${TOOLSHED_HOME:-$HOME/.toolshed}
TOOLSHED_EXEC_DIR=${TOOLSHED_EXEC_DIR:-$TOOLSHED_HOME/bin}
TOOLSHED_OPT_DIR=${TOOLSHED_OPT_DIR:-$TOOLSHED_HOME/opt}
TOOLSHED_STATE_DIR=${TOOLSHED_STATE_DIR:-$HOME/.local/state/toolshed}

# Where older Toolshed versions put packages (~/opt, as root /opt): installs found there are moved by
# `toolshed update`. Empty when packages are configured to stay there.
TOOLSHED_LEGACY_OPT_DIR=${TOOLSHED_LEGACY_OPT_DIR:-${_toolshed_legacy_opt:-$HOME/opt}}
[[ $TOOLSHED_LEGACY_OPT_DIR != "$TOOLSHED_OPT_DIR" ]] || TOOLSHED_LEGACY_OPT_DIR=
unset _toolshed_legacy_opt

# Where `toolshed discover` records releases (artifacts, licenses, provenance), so the checkout stays clean; read
# together with the checkout's metadata. `toolshed discover --into-checkout` sets it to the checkout's metadata.
TOOLSHED_METADATA_DIR=${TOOLSHED_METADATA_DIR:-$TOOLSHED_STATE_DIR/metadata}

TOOLSHED_NVM_DIR=${TOOLSHED_NVM_DIR:-$HOME/.nvm}
TOOLSHED_CLAUDE_SETTINGS=${TOOLSHED_CLAUDE_SETTINGS:-$HOME/.claude/settings.json}

TOOLSHED_NVM_GIT_DIR=${TOOLSHED_NVM_GIT_DIR:-$HOME/.cache/toolshed/nvm-git}

# Days a discovered release must be known before it becomes the default (0: at once). `--delay-days` overrides it.
TOOLSHED_DELAY_DAYS=${TOOLSHED_DELAY_DAYS:-0}

# Non-empty: offline mode. `toolshed update` and `toolshed available` do not pull a git checkout first (`--offline`
# sets it), and `toolshed discover` refuses to run. Installs never contact the git remote.
TOOLSHED_OFFLINE=${TOOLSHED_OFFLINE:-}

# TOOLSHED_GITHUB_TOKEN (not set here; export it): a GitHub token for GitHub API requests during discovery, which
# otherwise hit GitHub's low rate limit for unauthenticated clients. For example TOOLSHED_GITHUB_TOKEN=$(gh auth token).

# Set to 1 to keep superseded package versions in TOOLSHED_OPT_DIR; by default an install removes them once the new
# version is linked (never a pinned version or one a command still links into).
TOOLSHED_KEEP_VERSIONS=${TOOLSHED_KEEP_VERSIONS:-}
