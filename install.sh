#!/usr/bin/env bash
# Install this repo's styles into a Firefox profile.
#   ./install.sh [--parts core|extended|all] [--all-profiles | /path/to/profile]
#   ./install.sh --uninstall [--all-profiles | /path/to/profile]   (or ./uninstall.sh)
#     core      tabs, sidebar frame, toolbars, closed urlbar (the original set)
#     extended  popups/panels, findbar, infobars, in-content pages
#     all       both (default)
# Profile chrome/ becomes a real directory: classic/ is a symlink to the repo, so
# edits stay live; userChrome.css/userContent.css are generated import lists.
# Re-run with other --parts to switch. Without a path, uses the default profile;
# --all-profiles installs into every profile listed in profiles.ini instead.
# Also sets toolkit.legacyUserProfileCustomizations.stylesheets in user.js if needed.
# Works on Linux, macOS and Windows (Git Bash; not WSL, whose links Windows can't read).
# macOS: your terminal app needs Full Disk Access (System Settings > Privacy &
# Security > Full Disk Access) to read Firefox's profile under ~/Library.
set -euo pipefail
# -P: symlinks resolved, so it compares equal to readlink -f results below.
here=$(cd "$(dirname "$0")" && pwd -P)

parts=all
all_profiles=
action=install_into
while [ $# -gt 0 ]; do
  case $1 in
    --parts) parts=${2:-}; shift 2 || { echo "--parts needs a value" >&2; exit 1; } ;;
    --parts=*) parts=${1#*=}; shift ;;
    --all-profiles) all_profiles=1; shift ;;
    --uninstall) action=uninstall_from; shift ;;
    -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "unknown option: $1" >&2; exit 1 ;;
    *) break ;;
  esac
done
case $parts in core|extended|all) ;; *) echo "--parts must be core, extended or all" >&2; exit 1 ;; esac
[ -z "$all_profiles" ] || [ $# -eq 0 ] || { echo "--all-profiles takes no profile path" >&2; exit 1; }

case $(uname -s) in MINGW*|MSYS*|CYGWIN*) windows=1 ;; *) windows= ;; esac
# Switch prefix for cmd.exe: MSYS mangles /c, /J into paths, so it needs //c there.
case $(uname -s) in MINGW*|MSYS*) sw=// ;; *) sw=/ ;; esac

# Windows (Git Bash/MSYS2/Cygwin) paths like C:\Users\... -> /c/Users/...
to_unix() {
  if [ -n "$windows" ] && command -v cygpath >/dev/null; then cygpath -u "$1"; else printf '%s\n' "$1"; fi
}

# Linux (XDG and legacy), macOS, Windows.
bases=("$HOME/.config/mozilla/firefox" "$HOME/.mozilla/firefox"
       "$HOME/Library/Application Support/Firefox")
[ -n "${APPDATA:-}" ] && bases+=("$(to_unix "$APPDATA")/Mozilla/Firefox")
# Microsoft Store Firefox (a packaged app: its roaming data sits under LocalCache).
# Last, so a normal install's profiles win, as in install.ps1.
if [ -n "${LOCALAPPDATA:-}" ]; then
  for store in "$(to_unix "$LOCALAPPDATA")"/Packages/Mozilla.Firefox_*/LocalCache/Roaming/Mozilla/Firefox; do
    [ -d "$store" ] && bases+=("$store")
  done
fi

# A profiles.ini path (relative to base, absolute, or C:\...) as a unix path.
resolve_rel() {
  case $2 in
    /*) printf '%s\n' "$2" ;;
    [A-Za-z]:*) to_unix "$2" ;;
    *) printf '%s\n' "$1/$2" ;;
  esac
}

# Every [Profile...] in every profiles.ini found, existing directories only.
all_profile_dirs() {
  local base rel dir
  for base in "${bases[@]}"; do
    [ -f "$base/profiles.ini" ] || continue
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      dir=$(resolve_rel "$base" "$rel")
      [ -d "$dir" ] && printf '%s\n' "$dir"
    done < <(awk -F= '
      {sub(/\r$/,"")}
      /^\[/ {prof = /^\[Profile/; next}
      prof && $1 == "Path" {print $2}' "$base/profiles.ini")
  done | awk '!seen[$0]++'
}

find_profile() {
  local base rel dir best=
  local candidates=()
  for base in "${bases[@]}"; do
    [ -f "$base/profiles.ini" ] || continue
    # Each Firefox install that ever ran (release, ESR, Nightly, an old copy, ...)
    # has an [Install<hash>] section whose Default= is its profile. The hash comes
    # from the install path and can't be matched from here, so take every one, plus
    # the legacy Default=1 profile. Strip CRs: Windows writes CRLF.
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      dir=$(resolve_rel "$base" "$rel")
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
  cmd "${sw}c" mklink "${sw}J" "$(cygpath -w "$2")" "$(cygpath -w "$1")" >/dev/null 2>&1 && return
  echo "WARNING: could not symlink; copied instead. Re-run the installer (install.sh, or the curl line you installed with) after every edit." >&2
  cp -R "$1" "$2"
}

# macOS privacy protection blocks terminals from other apps' data until allowed.
mac_note() {
  [ "$(uname -s)" = Darwin ] || return 0
  cat >&2 <<'NOTE'
macOS may be blocking access: give your terminal app (Terminal, iTerm, VS Code, ...)
Full Disk Access in System Settings > Privacy & Security > Full Disk Access,
then quit and reopen the terminal and run the installer again
(install.sh, or the curl line you installed with).
NOTE
}

# Whether the stylesheets pref ends up true: the last uncommented user.js line for it
# wins (user.js is applied after prefs.js); without one, prefs.js decides.
stylesheets_enabled() {
  local re='^[[:space:]]*user_pref\("toolkit\.legacyUserProfileCustomizations\.stylesheets",[[:space:]]*(true|false)\)'
  local on='stylesheets",[[:space:]]*true'
  local last
  last=$(grep -Es "$re" "$1/user.js" | tail -n 1 || true)
  [ -n "$last" ] || last=$(grep -Es "$re" "$1/prefs.js" | tail -n 1 || true)
  printf '%s\n' "$last" | grep -Eq "$on"
}

# Install the chosen parts into one profile directory.
install_into() {
  local profile=$1 target=$1/chrome backup header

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

  # Firefox ignores userChrome.css without this pref. user.js is read at every start,
  # so this works even while Firefox is running.
  if ! stylesheets_enabled "$profile"; then
    # Don't glue onto a last line that has no newline.
    [ -s "$profile/user.js" ] && [ -n "$(tail -c 1 "$profile/user.js")" ] && echo >> "$profile/user.js"
    echo 'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);' >> "$profile/user.js"
    echo "enabled toolkit.legacyUserProfileCustomizations.stylesheets in $profile/user.js"
  fi
}

# A link (symlink or Windows junction) resolves somewhere other than its own path.
is_link() {
  [ -L "$1" ] || [ "$(readlink -f "$1")" != "$(readlink -f "$(dirname "$1")")/$(basename "$1")" ]
}

# The newest existing path among the arguments (backup names sort by date), or nothing.
newest() { ls -d "$@" 2>/dev/null | sort | tail -n 1 || true; }

# Undo install_into: remove what it generated and put back what it backed up.
uninstall_from() {
  local profile=$1 target=$1/chrome backup
  if [ -L "$target" ] && [ "$(readlink -f "$target")" = "$here/chrome" ]; then
    rm "$target"
    echo "removed old whole-directory link $target"
  elif ! grep -qs 'GENERATED by install.sh' "$target/userChrome.css"; then
    echo "nothing installed by install.sh in $profile"
    return 0
  else
    # Remove only the link: never rm -r through it (that would empty its target).
    # On Windows, cmd's rmdir (no /s) removes a junction or symlink, never contents.
    if [ -n "$windows" ] && cmd "${sw}c" rmdir "$(cygpath -w "$target/classic")" 2>/dev/null; then :
    elif is_link "$target/classic"; then rm "$target/classic"
    else rm -rf "$target/classic"  # a real copy, from a failed symlink
    fi
    rm -f "$target/userChrome.css"
    grep -qs 'GENERATED by install.sh' "$target/userContent.css" && rm -f "$target/userContent.css"
    echo "removed classic/, userChrome.css and userContent.css from $target"
    backup=$(newest "$target"/userContent.css.backup-*)
    if [ -n "$backup" ] && [ ! -e "$target/userContent.css" ]; then
      mv "$backup" "$target/userContent.css"
      echo "restored your userContent.css from $backup"
    fi
    rmdir "$target" 2>/dev/null || true  # only if nothing else is in it
  fi
  backup=$(newest "$target".backup-*)
  if [ -n "$backup" ]; then
    if [ -e "$target" ]; then
      echo "kept $target (it has other files); your earlier chrome/ is in $backup"
    else
      mv "$backup" "$target"
      echo "restored your earlier chrome/ from $backup"
    fi
  fi
}

if [ -n "$all_profiles" ]; then
  profiles=()  # no mapfile: macOS ships bash 3.2
  while IFS= read -r profile; do profiles+=("$profile"); done < <(all_profile_dirs)
  [ ${#profiles[@]} -gt 0 ] || { echo "no Firefox profiles found" >&2; mac_note; exit 1; }
  failed=0
  for profile in "${profiles[@]}"; do
    echo "== $profile"
    if ! ls "$profile" >/dev/null 2>&1; then
      echo "cannot read $profile; skipped" >&2; failed=1; continue
    fi
    $action "$profile"
  done
  [ $failed -eq 0 ] || mac_note
else
  profile=${1:-$(find_profile)} || { echo "no Firefox profile found; pass its path" >&2; mac_note; exit 1; }
  profile=$(to_unix "$profile")
  [ -d "$profile" ] || { echo "not a directory: $profile" >&2; mac_note; exit 1; }
  ls "$profile" >/dev/null 2>&1 || { echo "cannot read $profile" >&2; mac_note; exit 1; }
  $action "$profile"
fi
# get.sh's download folder: remove it once no profile links into it any more.
data_dir="${XDG_DATA_HOME:-$HOME/.local/share}/classic-firefox"
if [ "$action" = uninstall_from ] && [ -d "$data_dir" ] && [ "$here" = "$(cd "$data_dir" && pwd -P)" ]; then
  in_use=
  while IFS= read -r profile; do
    [ "$(readlink -f "$profile/chrome/classic" 2>/dev/null)" = "$here/chrome/classic" ] && in_use=$profile
  done < <(all_profile_dirs)
  if [ -n "$in_use" ]; then
    echo "kept $here: still used by $in_use"
  else
    rm -rf "$here"
    echo "removed the downloaded files in $here"
  fi
fi
echo "Restart Firefox to apply."
