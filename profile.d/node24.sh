#!/usr/bin/env bash

_node24_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
source "$_node24_root/env"
export NVM_DIR="$TOOLSHED_NVM_DIR"

if [[ -s "$NVM_DIR/nvm.sh" ]]; then
    . "$NVM_DIR/nvm.sh" --no-use
    # The version recorded as installed, else (installed before recording) the newest installed Node 24.
    if [[ -f $TOOLSHED_STATE_DIR/installed/node24 ]]; then
        nvm use --silent "$(head -n 1 -- "$TOOLSHED_STATE_DIR/installed/node24")"
    else
        nvm use --silent 24
    fi
fi
unset _node24_root
