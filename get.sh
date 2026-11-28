#!/usr/bin/env bash
# One-line installer for Linux and macOS, no git needed:
#   curl -fsSL https://raw.githubusercontent.com/tpaananen/firefox/main/get.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/tpaananen/firefox/main/get.sh | bash -s -- --parts core
# Downloads install.sh, uninstall.sh and chrome/ from the main branch into
# ${XDG_DATA_HOME:-~/.local/share}/classic-firefox and runs install.sh from there, passing
# every argument on (--parts, --all-profiles, a profile path). Run it again to update.
# CLASSIC_FIREFOX_ARCHIVE=<url or local .tar.gz> overrides the download (forks, testing).
# Everything sits in main so a half-downloaded script never runs.
set -euo pipefail

main() {
  local archive=${CLASSIC_FIREFOX_ARCHIVE:-https://codeload.github.com/tpaananen/firefox/tar.gz/refs/heads/main}
  local dest="${XDG_DATA_HOME:-$HOME/.local/share}/classic-firefox"
  local top
  tmp=$(mktemp -d)  # global: the EXIT trap runs after main returns
  trap 'rm -rf "$tmp"' EXIT

  echo "downloading $archive"
  if [ -f "$archive" ]; then
    cp "$archive" "$tmp/a.tar.gz"
  elif command -v curl >/dev/null; then
    curl -fsSL "$archive" -o "$tmp/a.tar.gz"
  elif command -v wget >/dev/null; then
    wget -qO "$tmp/a.tar.gz" "$archive"
  else
    echo "need curl or wget" >&2; exit 1
  fi

  # The archive's top directory (firefox-main/ from GitHub); only install.sh, chrome/
  # and (if present) uninstall.sh are needed, not the reference snapshot.
  top=$(tar -tzf "$tmp/a.tar.gz" | sed -n '1s|/.*||p')
  [ -n "$top" ] || { echo "empty or unreadable archive" >&2; exit 1; }
  mkdir "$tmp/x"
  tar -xzf "$tmp/a.tar.gz" -C "$tmp/x" --strip-components=1 "$top/install.sh" "$top/chrome"
  # Optional: older archives and forks may not have it.
  tar -xzf "$tmp/a.tar.gz" -C "$tmp/x" --strip-components=1 "$top/uninstall.sh" 2>/dev/null || true
  [ -f "$tmp/x/install.sh" ] && [ -d "$tmp/x/chrome/classic" ] || { echo "archive is missing install.sh or chrome/" >&2; exit 1; }

  # Same path every time, so the profile's chrome/classic link survives updates.
  mkdir -p "$(dirname "$dest")"
  rm -rf "$dest.new"
  mv "$tmp/x" "$dest.new"
  rm -rf "$dest"
  mv "$dest.new" "$dest"
  echo "installed files to $dest (run this command again to update)"

  bash "$dest/install.sh" "$@"
}

main "$@"
