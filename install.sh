#!/usr/bin/env bash
# Install this repo's styles into a Firefox profile.
#   ./install.sh [--parts core|extended|all] [/path/to/profile]
#     core      tabs, sidebar frame, toolbars, closed urlbar (the original set)
#     extended  popups/panels, findbar, infobars, in-content pages
#     all       both (default)
# Profile chrome/ becomes a real directory: classic/ is a symlink to the repo, so
# edits stay live; userChrome.css/userContent.css are generated import lists.
# Re-run with other --parts to switch. Without a path, uses the default profile.
# Works on Linux, macOS and Windows (Git Bash; not WSL, whose links Windows can't read).
# macOS: your terminal app needs Full Disk Access (System Settings > Privacy &
# Security > Full Disk Access) to read Firefox's profile under ~/Library.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)

parts=all
while [ $# -gt 0 ]; do
  case $1 in
    --parts) parts=${2:-}; shift 2 || { echo "--parts needs a value" >&2; exit 1; } ;;
    --parts=*) parts=${1#*=}; shift ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "unknown option: $1" >&2; exit 1 ;;
    *) break ;;
  esac
done
case $parts in core|extended|all) ;; *) echo "--parts must be core, extended or all" >&2; exit 1 ;; esac

case $(uname -s) in MINGW*|MSYS*|CYGWIN*) windows=1 ;; *) windows= ;; esac

# Windows (Git Bash/MSYS2/Cygwin) paths like C:\Users\... -> /c/Users/...
to_unix() {
  if [ -n "$windows" ] && command -v cygpath >/dev/null; then cygpath -u "$1"; else printf '%s\n' "$1"; fi
}

find_profile() {
  local base rel dir best=
  local candidates=()
  # Linux (XDG and legacy), macOS, Windows.
  local bases=("$HOME/.config/mozilla/firefox" "$HOME/.mozilla/firefox"
               "$HOME/Library/Application Support/Firefox")
  [ -n "${APPDATA:-}" ] && bases+=("$(to_unix "$APPDATA")/Mozilla/Firefox")
  for base in "${bases[@]}"; do
    [ -f "$base/profiles.ini" ] || continue
    # Each Firefox install that ever ran (release, ESR, Nightly, an old copy, ...)
    # has an [Install<hash>] section whose Default= is its profile. The hash comes
    # from the install path and can't be matched from here, so take every one, plus
    # the legacy Default=1 profile. Strip CRs: Windows writes CRLF.
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      case $rel in
        /*) dir=$rel ;;
        [A-Za-z]:*) dir=$(to_unix "$rel") ;;
        *) dir=$base/$rel ;;
      esac
      [ -d "$dir" ] && candidates+=("$dir")
    done < <(awk -F= '
      {sub(/\r$/,"")}
      /^\[/ {if (prof && dflt) print path; inst = /^\[Install/; prof = /^\[Profile/; path = ""; dflt = 0; next}
      inst && $1 == "Default" {print $2}
      prof && $1 == "Path" {path = $2}
      prof && $1 == "Default" && $2 == "1" {dflt = 1}
      END {if (prof && dflt) print path}' "$base/profiles.ini" | awk '!seen[$0]++')
    [ ${#candidates[@]} -gt 0 ] && break
  done
  [ ${#candidates[@]} -gt 0 ] || return 1
  if [ ${#candidates[@]} -eq 1 ]; then echo "${candidates[0]}"; return; fi
  # Several: the most recently used one (Firefox rewrites prefs.js as it runs).
  for dir in "${candidates[@]}"; do
    [ -z "$best" ] || [ "$dir/prefs.js" -nt "$best/prefs.js" ] && best=$dir
  done
  {
    echo "several Firefox profiles are defaults for some install; using the most recently used:"
    for dir in "${candidates[@]}"; do
      [ "$dir" = "$best" ] && echo "  * $dir" || echo "    $dir"
    done
    echo "pass a profile path to pick another (see about:profiles)."
  } >&2
  echo "$best"
}

# Symlink a directory. Git Bash's plain ln -s silently copies, so on Windows ask for
# a native symlink (needs Developer Mode or admin), then try a junction (needs
# neither), and only copy as a last resort.
link_dir() {
  [ -n "$windows" ] || { ln -s "$1" "$2"; return; }
  MSYS=winsymlinks:nativestrict CYGWIN=winsymlinks:nativestrict ln -s "$1" "$2" 2>/dev/null && return
  local sw=/; case $(uname -s) in MINGW*|MSYS*) sw=// ;; esac  # stop MSYS mangling /c, /J
  cmd "${sw}c" mklink "${sw}J" "$(cygpath -w "$2")" "$(cygpath -w "$1")" >/dev/null 2>&1 && return
  echo "WARNING: could not symlink; copied instead. Re-run install.sh after every edit." >&2
  cp -R "$1" "$2"
}

# macOS privacy protection blocks terminals from other apps' data until allowed.
mac_note() {
  [ "$(uname -s)" = Darwin ] || return 0
  cat >&2 <<'NOTE'
macOS may be blocking access: give your terminal app (Terminal, iTerm, VS Code, ...)
Full Disk Access in System Settings > Privacy & Security > Full Disk Access,
then quit and reopen the terminal and run install.sh again.
NOTE
}

profile=${1:-$(find_profile)} || { echo "no Firefox profile found; pass its path" >&2; mac_note; exit 1; }
profile=$(to_unix "$profile")
[ -d "$profile" ] || { echo "not a directory: $profile" >&2; mac_note; exit 1; }
ls "$profile" >/dev/null 2>&1 || { echo "cannot read $profile" >&2; mac_note; exit 1; }
target="$profile/chrome"

# Old installs symlinked the whole chrome/ dir to the repo: just drop that link.
if [ -L "$target" ] && [ "$(readlink -f "$target")" = "$here/chrome" ]; then
  rm "$target"
  echo "removed old whole-directory link $target"
fi
# Anything else that isn't a directory we generated before gets backed up.
if { [ -e "$target" ] || [ -L "$target" ]; } && ! grep -qs 'GENERATED by install.sh' "$target/userChrome.css"; then
  backup="$target.backup-$(date +%Y%m%d-%H%M%S)"
  mv "$target" "$backup"
  echo "moved existing chrome/ to $backup"
fi
mkdir -p "$target"
# Compare resolved paths only (no -L test): a Windows junction may not report as a
# symlink, and rm -rf through it would delete the repo's files.
if [ "$(readlink -f "$target/classic" 2>/dev/null)" != "$here/chrome/classic" ]; then
  rm -rf "$target/classic"
  link_dir "$here/chrome/classic" "$target/classic"
fi
echo "linked $target/classic -> $here/chrome/classic"

header="/* GENERATED by install.sh (parts: $parts) - re-run install.sh to change. */"
{
  echo "$header"
  echo '@import url("classic/tokens.css");'
  [ "$parts" = core ] || echo '@import url("classic/tokens-extended.css");'
  [ "$parts" = extended ] || echo '@import url("classic/core.css");'
  [ "$parts" = core ] || echo '@import url("classic/extended.css");'
} > "$target/userChrome.css"
if [ -e "$target/userContent.css" ] && ! grep -qs 'GENERATED by install.sh' "$target/userContent.css"; then
  mv "$target/userContent.css" "$target/userContent.css.backup-$(date +%Y%m%d-%H%M%S)"
  echo "backed up your own userContent.css"
fi
if [ "$parts" = core ]; then
  rm -f "$target/userContent.css"
else
  {
    echo "$header"
    echo '@import url("classic/tokens-content.css");'
    echo '@import url("classic/extended-content.css");'
  } > "$target/userContent.css"
fi
echo "wrote $target/userChrome.css$([ "$parts" = core ] || echo ' and userContent.css') (parts: $parts)"

if ! grep -qs 'toolkit.legacyUserProfileCustomizations.stylesheets", true' "$profile/prefs.js"; then
  echo 'NOTE: set toolkit.legacyUserProfileCustomizations.stylesheets = true in about:config'
fi
echo "Restart Firefox to apply."
