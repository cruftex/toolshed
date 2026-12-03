# Installation directories. Each value is a default: an exported, non-empty TOOLSHED_* variable overrides it.
# As root (effective UID 0) installs are system-wide; otherwise they go under $HOME.

if [[ ${EUID:-$(id -u)} == 0 ]]; then
    TOOLSHED_DOWNLOAD_DIR=${TOOLSHED_DOWNLOAD_DIR:-/var/cache/toolshed/downloads}
    TOOLSHED_BIN_DIR=${TOOLSHED_BIN_DIR:-/usr/local/bin}
    TOOLSHED_OPT_DIR=${TOOLSHED_OPT_DIR:-/opt}
    TOOLSHED_STATE_DIR=${TOOLSHED_STATE_DIR:-/var/lib/toolshed}
fi

TOOLSHED_DOWNLOAD_DIR=${TOOLSHED_DOWNLOAD_DIR:-$HOME/.cache/toolshed/downloads}
TOOLSHED_BIN_DIR=${TOOLSHED_BIN_DIR:-$HOME/.local/bin}
TOOLSHED_OPT_DIR=${TOOLSHED_OPT_DIR:-$HOME/opt}
TOOLSHED_STATE_DIR=${TOOLSHED_STATE_DIR:-$HOME/.local/state/toolshed}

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
