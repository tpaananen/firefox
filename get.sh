#!/usr/bin/env bash
# Kept for the old one-line installer URL; runs the latest release's get.sh.
# Fetches the latest release's get.sh and runs it with the same arguments
# (CLASSIC_FIREFOX_ARCHIVE passes through the environment). Everything sits in main() so a
# half-downloaded script never runs.
set -euo pipefail

main() {
  local url=https://github.com/tpaananen/firefox/releases/latest/download/get.sh
  local script
  script=$(curl -fsSL "$url") || { echo "could not download $url" >&2; exit 1; }
  exec bash -c "$script" get.sh "$@"
}

main "$@"
