#!/usr/bin/env bash
# Redo a release whose workflow failed before anything was published: moves the tag to the
# current main and pushes it again, so the release workflow runs on the fixed commit.
#   tools/rerelease.sh vX.Y.Z [--dry-run] [--yes] [--skip-tests]
# Refuses when GitHub already has a release for the tag (a published tag is never moved:
# release a new version). The checks, the tests and the questions are release.sh's.
set -euo pipefail
[ $# -ge 1 ] || { echo "usage: tools/rerelease.sh vX.Y.Z [--dry-run] [--yes] [--skip-tests]" >&2; exit 2; }
tag=$1
shift
exec "$(cd "$(dirname "$0")" && pwd -P)/release.sh" "$tag" --redo "$@"
