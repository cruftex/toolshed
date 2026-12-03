#!/usr/bin/env bash
# Build an install-only release tarball into output/: the files `toolshed install`/`update` need, without discovery,
# provenance, tests or CI. The version is the HEAD commit time in UTC, YYYY.MM.DD.HH.
# Usage: ./build.sh [--dirty]   (--dirty builds from the working tree, marked -dirty, without committing first)
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$root/lib/install.sh"
toolshed_init
_installer_require git tar gzip sha256sum

dirty=
case $# in
    0) ;;
    1) [[ $1 == --dirty ]] || { printf 'Usage: ./build.sh [--dirty]\n' >&2; exit 2; }; dirty=1 ;;
    *) printf 'Usage: ./build.sh [--dirty]\n' >&2; exit 2 ;;
esac

# Release contents, as patterns over repository paths. Anything else (new discovery files included) stays out.
release_patterns=(
    README.md env bin/toolshed prepare-nvm-git.sh
    lib/install.sh lib/tool.sh lib/records.sh lib/toolshed.sh lib/install-tool.sh lib/platform.sh lib/replace-nvm.py
    'tools/*.sh' 'profile.d/*.sh' 'belts/*.sh'
    'metadata/artifacts/*.psv' 'metadata/license/*' metadata/nvm.sh
)

in_release() {
    local pattern
    for pattern in "${release_patterns[@]}"; do
        # shellcheck disable=SC2053 # patterns are globs on purpose
        [[ $1 == $pattern ]] && return 0
    done
    return 1
}

cd -- "$root"
if [[ -z $dirty && -n $(git status --porcelain --untracked-files=no) ]]; then
    _installer_fail 'Uncommitted changes; commit them or use ./build.sh --dirty to try a build.'
fi
version=$(TZ=UTC git log -1 --format=%cd --date=format-local:%Y.%m.%d.%H HEAD)
[[ $version =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}\.[0-9]{2}$ ]] || _installer_fail "Unexpected version: $version"
commit_time=$(git log -1 --format=%ct HEAD)
name="toolshed-$version${dirty:+-dirty}"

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
for path in bin/toolshed lib/install-tool.sh env 'metadata/artifacts/claude.psv'; do
    [[ -f $staging/$name/$path ]] || _installer_fail "Release is missing $path"
done
printf '%s\n' "${name#toolshed-}" > "$staging/$name/VERSION"

archive="$name.tar.gz"
tar -C "$staging" --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$commit_time" \
    --mode='u+rwX,go+rX,go-w' --format=gnu -cf - "$name" | gzip -n -9 > "$staging/$archive"

# Sanity check the packed result: syntax, and that the command runs without the discovery files.
tar -C "$staging/check" -xzf "$staging/$archive"
while IFS= read -r -d '' path; do
    bash -n "$path" || _installer_fail "Syntax error in $path"
done < <(find "$staging/check/$name" -type f \( -name '*.sh' -o -path '*/bin/toolshed' -o -name env \) -print0)
mkdir -p -- "$staging/home"
HOME="$staging/home" "$staging/check/$name/bin/toolshed" available > /dev/null ||
    _installer_fail 'toolshed available failed in the release'
[[ $(HOME="$staging/home" "$staging/check/$name/bin/toolshed" version) == "${name#toolshed-}" ]] ||
    _installer_fail 'toolshed version does not report the release version'

mkdir -p -- "$root/output"
(cd -- "$staging" && sha256sum -- "$archive" > "$archive.sha256")
mv -f -- "$staging/$archive" "$root/output/$archive"
mv -f -- "$staging/$archive.sha256" "$root/output/$archive.sha256"
printf 'Built %s (%s files)\n  %s\n  %s\n' "${name#toolshed-}" "$(wc -l < "$staging/files")" \
    "$root/output/$archive" "$root/output/$archive.sha256"
