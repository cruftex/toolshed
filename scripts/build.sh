#!/usr/bin/env bash
# Build install-only release tarballs (toolshed.tar.gz and zstd toolshed.tar.zst, each with a .sha256) into
# output/<version>/: the files `toolshed install`/`update` need, without discovery, provenance, tests, CI or license
# texts (only their short names), in a top-level directory toolshed/. The version is the HEAD commit time in UTC,
# YYYY.MM.DD.HH; like the release tag, only the directory and toolshed/VERSION carry it.
# Usage: scripts/build.sh [--dirty]   (--dirty builds from the working tree, marked -dirty, without committing first)
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$root/lib/install.sh"
source "$root/lib/tool.sh"
toolshed_init
_installer_require git tar gzip zstd sha256sum

dirty=
case $# in
    0) ;;
    1) [[ $1 == --dirty ]] || { printf 'Usage: scripts/build.sh [--dirty]\n' >&2; exit 2; }; dirty=1 ;;
    *) printf 'Usage: scripts/build.sh [--dirty]\n' >&2; exit 2 ;;
esac

# Release contents, as patterns over repository paths. Anything else (new discovery files included) stays out.
release_patterns=(
    README.md LICENSE bin/toolshed lib/env.sh
    lib/install.sh lib/tool.sh lib/records.sh lib/toolshed.sh lib/install-tool.sh lib/platform.sh lib/replace-nvm.py
    'tools/*.sh' 'profile.d/*.sh' 'belts/*.sh'
    'metadata/artifacts/*.psv' 'metadata/license/*.name.txt' metadata/nvm.sh
)


in_release() {
    local pattern
    for pattern in "${release_patterns[@]}"; do
        # shellcheck disable=SC2053 # patterns are globs on purpose
        [[ $1 == $pattern ]] && return 0
    done
    return 1
}

# Keep the newest KEEP versions in the artifact table FILE (all their rows, license rows included); print a note
# when versions were dropped.
prune_versions() {
    local file=$1 keep=$2 kept total
    total=$(awk -F'|' 'NR > 1 {print $1}' "$file" | sort -u | wc -l)
    (( total > keep )) || return 0
    kept=$(awk -F'|' 'NR > 1 {print $1}' "$file" | sort -uV | tail -n "$keep")
    awk -F'|' -v kept="$kept" 'BEGIN {n = split(kept, list, "\n"); for (i = 1; i <= n; i++) keep[list[i]] = 1}
        NR == 1 || ($1 in keep)' "$file" > "$file.pruned"
    mv -f -- "$file.pruned" "$file"
    printf '  %s: %s -> %s versions\n' "${file##*/}" "$total" "$keep"
}

# Remove license name files that no artifact table under the release DIRECTORY refers to any more.
prune_license_names() {
    local directory=$1 path digest
    for path in "$directory"/metadata/license/*.name.txt; do
        [[ -f $path ]] || continue
        digest=${path##*/}
        digest=${digest%.name.txt}
        grep -qF "|$digest|" "$directory"/metadata/artifacts/*.psv || rm -f -- "$path"
    done
}

cd -- "$root"
if [[ -z $dirty && -n $(git status --porcelain --untracked-files=no) ]]; then
    _installer_fail 'Uncommitted changes; commit them or use scripts/build.sh --dirty to try a build.'
fi
version=$(TZ=UTC git log -1 --format=%cd --date=format-local:%Y.%m.%d.%H HEAD)
[[ $version =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}\.[0-9]{2}$ ]] || _installer_fail "Unexpected version: $version"
commit_time=$(git log -1 --format=%ct HEAD)
version+=${dirty:+-dirty}
name=toolshed

stage_directory staging
mkdir -p -- "$staging/source" "$staging/$name" "$staging/check"
if [[ -n $dirty ]]; then
    source_dir=$root
    candidates=$(git ls-files -z -co --exclude-standard | tr '\0' '\n')
else
    git archive --format=tar HEAD | tar -x -C "$staging/source"
    source_dir=$staging/source
    candidates=$(git ls-tree -r -z --name-only HEAD | tr '\0' '\n')
fi
: > "$staging/files"
while IFS= read -r path; do
    [[ -n $path && -f $source_dir/$path ]] && in_release "$path" && printf '%s\n' "$path" >> "$staging/files"
done <<< "$candidates"
[[ -s $staging/files ]] || _installer_fail 'No release files selected.'
tar -C "$source_dir" -cf - -T "$staging/files" | tar -C "$staging/$name" -xf -
# A release keeps every recorded version, so build-tool pins stay installable with newer releases. Fast-moving tools
# set `release_versions=N` in their descriptor: the release keeps only the newest N versions of their table.
for path in "$staging/$name"/tools/*.sh; do
    keep=$(descriptor_value "$path" release_versions '')
    [[ $keep ]] || continue
    [[ $keep =~ ^[1-9][0-9]*$ ]] || _installer_fail "Invalid release_versions in ${path##*/}: $keep"
    table=$(descriptor_value "$path" table "$(basename -- "$path" .sh)")
    [[ ! -f $staging/$name/metadata/artifacts/$table.psv ]] ||
        prune_versions "$staging/$name/metadata/artifacts/$table.psv" "$keep"
done
prune_license_names "$staging/$name"
for path in bin/toolshed lib/install-tool.sh lib/env.sh 'metadata/artifacts/claude.psv'; do
    [[ -f $staging/$name/$path ]] || _installer_fail "Release is missing $path"
done
printf '%s\n' "$version" > "$staging/$name/VERSION"

archive="$name.tar.gz"
zstd_archive="$name.tar.zst"
tar -C "$staging" --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$commit_time" \
    --mode='u+rwX,go+rX,go-w' --format=gnu -cf "$staging/$name.tar" "$name"
gzip -n -9 -c "$staging/$name.tar" > "$staging/$archive"
# Level 19 is the highest without --ultra, whose larger window costs memory when decompressing.
zstd -q -19 --no-progress -c "$staging/$name.tar" > "$staging/$zstd_archive"
zstd -q -dc "$staging/$zstd_archive" | cmp -s - "$staging/$name.tar" || _installer_fail 'zstd archive does not round-trip'

# Sanity check the packed result: syntax, and that the command runs without the discovery files.
tar -C "$staging/check" -xzf "$staging/$archive"
while IFS= read -r -d '' path; do
    bash -n "$path" || _installer_fail "Syntax error in $path"
done < <(find "$staging/check/$name" -type f \( -name '*.sh' -o -path '*/bin/toolshed' \) -print0)
mkdir -p -- "$staging/home"
HOME="$staging/home" "$staging/check/$name/bin/toolshed" available > /dev/null ||
    _installer_fail 'toolshed available failed in the release'
[[ $(HOME="$staging/home" "$staging/check/$name/bin/toolshed" version) == "$version" ]] ||
    _installer_fail 'toolshed version does not report the release version'

output="$root/output/$version"
mkdir -p -- "$output"
for file in "$archive" "$zstd_archive"; do
    (cd -- "$staging" && sha256sum -- "$file" > "$file.sha256")
    mv -f -- "$staging/$file" "$output/$file"
    mv -f -- "$staging/$file.sha256" "$output/$file.sha256"
done
printf 'Built %s (%s files)\n' "$version" "$(find "$staging/check/$name" -type f | wc -l)"
for file in "$archive" "$zstd_archive"; do
    printf '  %s (%s bytes)\n  %s\n' "$output/$file" "$(wc -c < "$output/$file")" "$output/$file.sha256"
done
