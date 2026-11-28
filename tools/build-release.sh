#!/usr/bin/env bash
# Builds the release assets for a tag, used by the release workflow and by
# tools/release.sh (dry run), so both build the same thing:
#   tools/build-release.sh vX.Y.Z[-name.N] OUTDIR [REF]      (REF defaults to the tag, else HEAD)
# OUTDIR gets:
#   classic-firefox.tar.gz, classic-firefox.zip   installer/ (no tests/) and chrome/ only,
#                                                 under one top folder, classic-firefox/
#   get.sh, get.ps1                               installer/get.* with the tag, the archive
#                                                 SHA-256 and the stable releases up to
#                                                 this one baked in (@VERSION@,
#                                                 @SHA256_TGZ@, @SHA256_ZIP@, @RELEASES@)
#   SHA256SUMS                                    hashes of the four files
# Env RELEASES: the published stable tags (default: the git tags), for @RELEASES@.
# bash 3.2 compatible (macOS): no sed -i, shasum fallback.
set -euo pipefail

tag=${1:-}
out=${2:-}
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[a-z]+\.[0-9]+)?$ ]] || { echo "usage: $0 vX.Y.Z[-name.N] OUTDIR [REF]" >&2; exit 2; }
[ -n "$out" ] || { echo "usage: $0 vX.Y.Z[-name.N] OUTDIR [REF]" >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$root"
ref=${3:-}
if [ -z "$ref" ]; then
  if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then ref=$tag; else ref=HEAD; fi
fi

sha256() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

mkdir -p "$out"
out=$(cd "$out" && pwd -P)
rm -f "$out/classic-firefox.tar.gz" "$out/classic-firefox.zip" "$out/get.sh" "$out/get.ps1" "$out/SHA256SUMS"

# Not reference/ (large, deep paths), not the tests.
spec=(installer chrome ':(exclude)installer/tests')
git archive --format=tar.gz --prefix=classic-firefox/ -o "$out/classic-firefox.tar.gz" "$ref" -- "${spec[@]}"
git archive --format=zip --prefix=classic-firefox/ -o "$out/classic-firefox.zip" "$ref" -- "${spec[@]}"

# The assets must hold the installers and the styles, and nothing else.
list=$(tar -tzf "$out/classic-firefox.tar.gz")
for need in classic-firefox/installer/install.sh classic-firefox/chrome/classic/core.css; do
  printf '%s\n' "$list" | grep -q -x "$need" || { echo "archive is missing $need" >&2; exit 1; }
done
if printf '%s\n' "$list" | grep -q -E '^classic-firefox/(reference|installer/tests)/'; then
  echo "archive contains reference/ or installer/tests/" >&2; exit 1
fi

tgz=$(sha256 "$out/classic-firefox.tar.gz")
zip=$(sha256 "$out/classic-firefox.zip")

# Every stable release up to this one, oldest first (a preview's list is the stable releases
# that exist; the new tag counts when it is stable). get.* pick the one that fits Firefox.
# RELEASES (words or lines; even empty) replaces the git tags as the source: the release workflow gives
# the published releases, so a tag whose release failed is never offered.
releases=$( { if [ -n "${RELEASES+set}" ]; then printf '%s\n' $RELEASES; else git tag --list 'v[0-9]*'; fi; echo "$tag"; } | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' |
  sort -t. -k1.2,1n -k2,2n -k3,3n | uniq | tr '\n' ' ' | sed 's/ $//' )
if [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  # nothing above the new tag (an older tag may be rebuilt)
  releases=$(printf '%s\n' $releases | awk -v t="$tag" 'BEGIN{keep=1} keep{print} $0==t{keep=0}' | tr '\n' ' ' | sed 's/ $//')
fi

# The scripts come from the same ref as the archives, not the working tree.
for f in get.sh get.ps1; do
  git show "$ref:installer/$f" |
    sed -e "s/@VERSION@/$tag/g" -e "s/@SHA256_TGZ@/$tgz/g" -e "s/@SHA256_ZIP@/$zip/g" -e "s/@RELEASES@/$releases/g" > "$out/$f"
  # Windows PowerShell 5.1 reads a charset-less download as Latin-1: keep the scripts ASCII.
  if LC_ALL=C grep -q -n '[^ -~	]' "$out/$f"; then echo "$f contains non-ASCII characters" >&2; exit 1; fi
  # get.* test for "unbaked" with a pattern (@*@), never the placeholder text itself.
  if grep -q -E '@(VERSION|SHA256_TGZ|SHA256_ZIP|RELEASES)@' "$out/$f"; then
    echo "$f still has placeholders after baking" >&2; exit 1
  fi
done

(cd "$out" && for f in classic-firefox.tar.gz classic-firefox.zip get.sh get.ps1; do
  printf '%s  %s\n' "$(sha256 "$f")" "$f"
done > SHA256SUMS)

echo "built $tag in $out:"
sed 's/^/  /' "$out/SHA256SUMS"
