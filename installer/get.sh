#!/usr/bin/env bash
# One-line installer for Linux and macOS, no git needed:
#   curl -fsSL https://raw.githubusercontent.com/tpaananen/firefox/main/installer/get.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/tpaananen/firefox/main/installer/get.sh | bash -s -- --parts core
# Downloads installer/install.sh, installer/uninstall.sh and chrome/ from the main branch
# into ${XDG_DATA_HOME:-~/.local/share}/classic-firefox and runs install.sh from there, passing
# every argument on (--parts, --all-profiles, -y/--yes, a profile path). Run it again to
# update. install.sh lists its changes and asks first (on the terminal, not stdin).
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
  # and (if present) uninstall.sh are needed, not the reference snapshot. The download
  # keeps the repo layout: install.sh finds chrome/ next to its installer/ folder.
  top=$(tar -tzf "$tmp/a.tar.gz" | sed -n '1s|/.*||p')
  [ -n "$top" ] || { echo "empty or unreadable archive" >&2; exit 1; }
  mkdir "$tmp/x"
  tar -xzf "$tmp/a.tar.gz" -C "$tmp/x" --strip-components=1 "$top/installer/install.sh" "$top/chrome" 2>/dev/null ||
    { echo "archive is missing installer/install.sh or chrome/ (an older layout?)" >&2; exit 1; }
  # Optional: forks may leave it out.
  tar -xzf "$tmp/a.tar.gz" -C "$tmp/x" --strip-components=1 "$top/installer/uninstall.sh" 2>/dev/null || true
  [ -f "$tmp/x/installer/install.sh" ] && [ -d "$tmp/x/chrome/classic" ] || { echo "archive is missing installer/install.sh or chrome/" >&2; exit 1; }

  # Same path every time, so the profile's chrome/classic link survives updates.
  mkdir -p "$(dirname "$dest")"
  rm -rf "$dest.new"
  mv "$tmp/x" "$dest.new"
  # Keep the replaced download in .previous, so install.sh can show what changed. The
  # glob skips dotfiles, so the older .previous isn't nested inside; an empty folder's
  # unexpanded glob fails -e.
  if [ -d "$dest" ]; then
    mkdir "$dest.new/.previous"
    for item in "$dest"/*; do [ -e "$item" ] && cp -R "$item" "$dest.new/.previous/"; done
  fi
  rm -rf "$dest"
  mv "$dest.new" "$dest"
  echo "installed files to $dest (run this command again to update)"

  # 3: install.sh stopped before changing any profile (declined, no one to ask, or an error
  # before the question). The profile links into $dest, so put back what was there before
  # this run: the earlier download, or nothing. If a step fails, $dest keeps the new
  # version rather than vanishing (that would break the profile's link). Done here, not in
  # install.sh: Git Bash keeps install.sh open while it runs.
  local status=0
  bash "$dest/installer/install.sh" "$@" || status=$?
  if [ "$status" -eq 3 ]; then
    if [ -d "$dest/.previous" ]; then
      local still="could not restore the earlier download; the new version is still in $dest: run get.sh again"
      rm -rf "$dest.declined"
      if ! mv "$dest" "$dest.declined"; then
        echo "$still" >&2
      elif mv "$dest.declined/.previous" "$dest"; then
        rm -rf "$dest.declined"
        echo "kept the earlier download in $dest"
      elif mv "$dest.declined" "$dest"; then
        echo "$still" >&2
      else
        echo "could not restore the earlier download; the new version is in $dest.declined: rename it to $dest" >&2
      fi
    else
      rm -rf "$dest"
      echo "removed the new download in $dest"
    fi
    exit 1
  fi
  exit "$status"
}

main "$@"
