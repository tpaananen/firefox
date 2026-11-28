#!/usr/bin/env bash
# Link this repo's chrome/ into a Firefox profile.
#   ./install.sh                 -> default profile from profiles.ini
#   ./install.sh /path/to/profile
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)

find_profile() {
  local base
  for base in "$HOME/.config/mozilla/firefox" "$HOME/.mozilla/firefox"; do
    [ -f "$base/profiles.ini" ] || continue
    # The [Install...] section's Default= is the profile this Firefox install uses.
    local rel
    rel=$(awk -F= '/^\[Install/{s=1;next} /^\[/{s=0} s&&$1=="Default"{print $2; exit}' "$base/profiles.ini")
    [ -n "$rel" ] || rel=$(awk -F= '/^Path=/{p=$2} /^Default=1/{print p; exit}' "$base/profiles.ini")
    [ -n "$rel" ] && { case $rel in /*) echo "$rel";; *) echo "$base/$rel";; esac; return; }
  done
  return 1
}

profile=${1:-$(find_profile)} || { echo "no Firefox profile found; pass its path" >&2; exit 1; }
[ -d "$profile" ] || { echo "not a directory: $profile" >&2; exit 1; }
target="$profile/chrome"

if [ -L "$target" ] && [ "$(readlink -f "$target")" = "$here/chrome" ]; then
  echo "already linked: $target"
else
  if [ -e "$target" ] || [ -L "$target" ]; then
    backup="$target.backup-$(date +%Y%m%d-%H%M%S)"
    mv "$target" "$backup"
    echo "moved existing chrome/ to $backup"
  fi
  ln -s "$here/chrome" "$target"
  echo "linked $target -> $here/chrome"
fi

if ! grep -qs 'toolkit.legacyUserProfileCustomizations.stylesheets", true' "$profile/prefs.js"; then
  echo 'NOTE: set toolkit.legacyUserProfileCustomizations.stylesheets = true in about:config'
fi
echo "Restart Firefox to apply."
