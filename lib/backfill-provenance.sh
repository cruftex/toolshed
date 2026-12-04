#!/usr/bin/env bash
# Usage: lib/backfill-provenance.sh [--into-checkout] [--latest] TOOL... — record the archive download (last-modified,
# CDN digests, peer) in the provenance of each recorded release of TOOL that lacks it, or with --latest only of the
# newest; every archive is downloaded again and verified (`backfill_provenance`). Records go to TOOLSHED_METADATA_DIR
# (see env), or with --into-checkout into the checkout's metadata.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/update.sh"
latest=''
while [[ ${1:-} == --* ]]; do
    case $1 in
        --into-checkout) export TOOLSHED_METADATA_DIR=$(cd -- "$_installer_library_dir/.." && pwd)/metadata ;;
        --latest) latest=latest ;;
        *) _installer_fail "Unknown option: $1" ;;
    esac
    shift
done
discovery_init
(( $# )) || _installer_fail 'Usage: backfill-provenance.sh [--into-checkout] [--latest] TOOL...'
for name; do
    backfill_provenance "$name" "$latest"
done
