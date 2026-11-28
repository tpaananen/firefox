#!/usr/bin/env bash
# Moved to installer/get.sh; kept so the old one-line installer URL still works.
# Fetches installer/get.sh and runs it with the same arguments (CLASSIC_FIREFOX_ARCHIVE
# passes through the environment). Everything sits in main so a half-downloaded script
# never runs.
set -euo pipefail

main() {
  local url=https://raw.githubusercontent.com/tpaananen/firefox/main/installer/get.sh
  local script
  script=$(curl -fsSL "$url") || { echo "could not download $url" >&2; exit 1; }
  exec bash -c "$script" get.sh "$@"
}

main "$@"
