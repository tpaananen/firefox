#!/usr/bin/env bash
# Cuts a release: checks that main is ready, builds the assets once as a dry run, then
# tags and pushes the tag. The release workflow (.github/workflows/release.yml) builds and
# publishes the GitHub release from the tag.
#   tools/release.sh [patch|minor|vX.Y.Z[-name.N]] [--preview] [--redo] [--dry-run] [--yes] [--skip-tests]
# Versions are Firefox-major.minor.patch: the major is the Firefox major the styles are
# for, so a new one is always typed in full (v162.0.0), never bumped. The first release is
# $RELEASE_FIRST (default v161.0.0). Default is patch. --preview makes a preview of
# that version: vX.Y.Z-preview.N, N counting up (a GitHub pre-release: never "latest", so
# only its own URL installs it). An explicit vX.Y.Z-rc.1 style tag is a preview too.
# Releasing vX.Y.Z later needs no preview first.
# --redo (tools/rerelease.sh): move an existing tag to HEAD when its release workflow failed
# and no release was published (checked against GitHub: a published tag is never moved, release
# a new version instead). Needs the exact version: tools/rerelease.sh v161.0.0. --dry-run stops after the dry build and
# changes nothing. It never edits files or commits; run it yourself.
# Exit: 0 done, 1 refused/failed, 2 usage, 3 stopped before changing anything (answered
# no, or no one to ask and no --yes).
# Env: RELEASE_BUILD_SCRIPT (tests), RELEASE_BRANCH (default main), RELEASE_REMOTE (origin).
# bash 3.2 compatible (macOS).
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$root"
branch=${RELEASE_BRANCH:-main}
remote=${RELEASE_REMOTE:-origin}
first=${RELEASE_FIRST:-v161.0.0}
build=${RELEASE_BUILD_SCRIPT:-$root/tools/build-release.sh}

bump=patch preview= redo= dry= yes= skip_tests=
for a in "$@"; do
  case $a in
    --dry-run) dry=1 ;;
    --yes|-y) yes=1 ;;
    --skip-tests) skip_tests=1 ;;
    --preview) preview=1 ;;
    --redo) redo=1 ;;
    patch|minor) bump=$a ;;
    major) echo "release: the major is the Firefox major: give it, like tools/release.sh v162.0.0" >&2; exit 2 ;;
    v[0-9]*|[0-9]*) bump=v${a#v} ;;
    *) echo "usage: tools/release.sh [patch|minor|vX.Y.Z[-name.N]] [--preview] [--redo] [--dry-run] [--yes] [--skip-tests]" >&2; exit 2 ;;
  esac
done

die() { echo "release: $*" >&2; exit 1; }
if [ -n "$redo" ]; then
  [[ $bump =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[a-z]+\.[0-9]+)?$ ]] || die "--redo needs the exact version, like: tools/rerelease.sh v161.0.0"
fi
# The HTTP status of a URL (000: no answer). RELEASE_PUBLISHED_CHECK (tests) replaces curl.
http_code() {
  if [ -n "${RELEASE_PUBLISHED_CHECK:-}" ]; then "$RELEASE_PUBLISHED_CHECK" "$1"
  else curl -s -o /dev/null -w '%{http_code}' -I --max-time 20 "$1" || echo 000; fi
}
tag_created=
scratch=
cleanup() {
  [ -z "$scratch" ] || rm -rf "$scratch"
  if [ -n "$tag_created" ]; then git tag -d "$tag_created" >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT

# Ctrl+C before anything is changed counts as "stopped" (exit 3), like install.sh.
trap 'exit 3' INT

# --- preflight ----------------------------------------------------------------------
[ "$(git rev-parse --abbrev-ref HEAD)" = "$branch" ] || die "not on $branch"
[ -z "$(git status --porcelain)" ] || die "working tree is not clean"
git fetch -q --tags "$remote" || die "could not fetch $remote"
head=$(git rev-parse HEAD)
[ "$head" = "$(git rev-parse "$remote/$branch")" ] || die "$branch differs from $remote/$branch (push or pull first)"

# --- version ------------------------------------------------------------------------
# latest = the newest stable tag; previews (vX.Y.Z-name.N) never count as the base.
latest=$(git tag --list 'v[0-9]*' --sort=-v:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | grep -v -x -- "${redo:+$bump}" | head -n 1 || true)

case $bump in
  patch|minor)
    if [ -z "$latest" ]; then
      base=$first
    else
      IFS=. read -r maj min pat <<EOF
${latest#v}
EOF
      case $bump in
        minor) base=v$maj.$((min + 1)).0 ;;
        patch) base=v$maj.$min.$((pat + 1)) ;;
      esac
    fi
    tag=$base
    if [ -n "$preview" ]; then
      n=$(git tag --list "$base-preview.*" | sed 's/.*\.//' | sort -n | tail -n 1)
      tag=$base-preview.$(( ${n:-0} + 1 ))
    fi ;;
  *)
    [[ $bump =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[a-z]+\.[0-9]+)?$ ]] || die "$bump is not a version like v1.2.3 or v1.2.3-rc.1"
    tag=$bump
    base=${tag%%-*}
    if [ "$tag" != "$base" ]; then preview=1
    elif [ -n "$preview" ]; then die "--preview with a stable version: name it, like $tag-preview.1"; fi
    if [ -z "$latest" ]; then
      # The first release starts the scheme: N.0.0 with N at least the first major.
      fmaj=${first#v}; fmaj=${fmaj%%.*}; nmaj=${base#v}; nmaj=${nmaj%%.*}
      { [ "$nmaj" -ge "$fmaj" ] && [ "$base" = "v$nmaj.0.0" ]; } || die "the first release is $first (or a later Firefox major, vN.0.0), not $base"
    else
      # The version (without -name.N) must be greater than the latest stable, compared
      # field by field (not as text).
      newer=$(printf '%s\n%s\n' "$latest" "$base" | sort -t. -k1.2,1n -k2,2n -k3,3n | tail -n 1)
      { [ "$newer" = "$base" ] && [ "$base" != "$latest" ]; } || die "$base is not newer than $latest"
      # A new Firefox major starts at N.0.0.
      lmaj=${latest#v}; lmaj=${lmaj%%.*}; nmaj=${base#v}; nmaj=${nmaj%%.*}
      if [ "$nmaj" -gt "$lmaj" ] && [ "$base" != "v$nmaj.0.0" ]; then die "a new Firefox major starts at v$nmaj.0.0, not $base"; fi
    fi ;;
esac
have_local= have_remote=
git rev-parse -q --verify "refs/tags/$tag" >/dev/null && have_local=1
git ls-remote --exit-code --tags "$remote" "refs/tags/$tag" >/dev/null 2>&1 && have_remote=1
old_target=
if [ -n "$redo" ]; then
  [ -n "$have_local$have_remote" ] || die "nothing to redo: tag $tag doesn't exist (use tools/release.sh)"
  # Only a tag without a release is moved. A published one is what people installed.
  repo_url=$(git remote get-url "$remote" | sed -E 's#^(ssh://)?git@github.com[:/]#https://github.com/#; s#\.git$##')
  code=$(http_code "$repo_url/releases/download/$tag/get.sh")
  case $code in
    404) ;;
    000) die "could not check whether $tag was published ($repo_url); not moving it" ;;
    *) die "$tag is published (HTTP $code): a published tag is never moved; release a new version" ;;
  esac
  old_target=$(git rev-parse --short "refs/tags/$tag^{commit}" 2>/dev/null || true)
else
  [ -z "$have_local" ] || die "tag $tag already exists"
  [ -z "$have_remote" ] || die "tag $tag already exists on $remote"
fi

# Nothing to release, and what the release is compared with in the list below.
if [ -n "$redo" ]; then
  prev=$latest  # redoing a tag: no "nothing to release" check, the same commit is fine
elif [ -n "$preview" ]; then
  [ -z "$(git tag --points-at "$head" --list "$base-*")" ] || die "nothing to release: this commit already has a preview of $base"
  prev=$(git tag --list "$base-preview.*" | sed 's/.*\.//' | sort -n | tail -n 1)
  if [ -n "$prev" ]; then prev=$base-preview.$prev; else prev=$latest; fi
else
  if [ -n "$latest" ] && [ "$head" = "$(git rev-parse "$latest^{commit}")" ]; then
    die "nothing to release: $latest is already the latest commit"
  fi
  prev=$latest
fi

# --- tests and a dry build ----------------------------------------------------------
if [ -z "$skip_tests" ]; then
  echo "== bash installer/tests/test-install.sh"
  bash installer/tests/test-install.sh > /dev/null 2>&1 || { bash installer/tests/test-install.sh 2>&1 | grep '^FAIL' >&2 || true; die "the bash tests fail"; }
  if command -v pwsh >/dev/null; then
    echo "== pwsh installer/tests/test-install.ps1"
    pwsh -NoProfile -File installer/tests/test-install.ps1 > /dev/null 2>&1 || die "the PowerShell tests fail"
  else
    echo "== pwsh not found: PowerShell tests skipped (CI runs them on the tag)"
  fi
fi
scratch=$(mktemp -d)
echo "== dry build"
"$build" "$tag" "$scratch" "$head" || die "the dry build fails"

# --- show and confirm ---------------------------------------------------------------
echo
echo "release ${prev:-(first release)} -> $tag${preview:+ (preview: a GitHub pre-release, not offered as latest)}"
[ -z "$redo" ] || echo "redo: $tag has no published release; it moves from ${old_target:-(not on this machine)} to $(git rev-parse --short HEAD)"
if [ -n "$prev" ]; then git log --oneline "$prev..HEAD" | sed 's/^/  /'; else git log --oneline | sed 's/^/  /'; fi
echo "assets: classic-firefox.tar.gz classic-firefox.zip get.sh get.ps1 SHA256SUMS"
if [ -n "$dry" ]; then echo "dry run: nothing tagged or pushed"; exit 0; fi

if [ -z "$yes" ]; then
  if ! { : < /dev/tty; } 2>/dev/null; then echo "release: no terminal to ask on; use --yes" >&2; exit 3; fi
  verb=Tag; [ -z "$redo" ] || verb="Move tag"
  printf '%s %s and push it to %s? [y/N] ' "$verb" "$tag" "$remote" > /dev/tty
  read -r answer < /dev/tty || answer=
  case $answer in y|Y|yes|YES) ;; *) echo "stopped, nothing changed"; exit 3 ;; esac
fi

# --- tag and push -------------------------------------------------------------------
trap - INT
if [ -n "$redo" ]; then
  # Remove the old tag first; if the push below fails the tag is simply gone (locally too),
  # and a plain tools/release.sh <version> makes it again.
  [ -z "$have_remote" ] || git push -q "$remote" ":refs/tags/$tag" || die "could not delete $tag on $remote"
  [ -z "$have_local" ] || git tag -d "$tag" >/dev/null
fi
git tag -a "$tag" -m "$tag" "$head"
tag_created=$tag
git push -q "$remote" "refs/tags/$tag" || die "could not push $tag (local tag removed)"
tag_created=
echo "pushed $tag: the release workflow publishes it"
repo_url=$(git remote get-url "$remote" | sed -E 's#^(ssh://)?git@github.com[:/]#https://github.com/#; s#\.git$##')
echo "  $repo_url/actions"
echo "  curl -fsSL $repo_url/releases/download/$tag/get.sh | bash"
