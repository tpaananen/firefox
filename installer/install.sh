#!/usr/bin/env bash
# Install this repo's styles into a Firefox profile.
#   installer/install.sh [--parts core|extended|all] [-y|--yes] [--all-profiles | /path/to/profile]
#   installer/install.sh --uninstall [-y|--yes] [--all-profiles | /path/to/profile]   (or installer/uninstall.sh)
#   installer/install.sh --print-firefox-major [--all-profiles | /path/to/profile]
#     changes nothing: prints the Firefox major the profile last ran with, from
#     compatibility.ini, or nothing if unknown (with --all-profiles: the most recently used
#     profile that has one). get.sh uses it to pick the matching release.
#     core      tabs, sidebar frame, toolbars, closed urlbar (the original set)
#     extended  popups/panels, findbar, infobars, in-content pages
#     all       both (default)
# Profile chrome/ becomes a real directory: classic/ is a symlink to the repo, so
# edits stay live; userChrome.css/userContent.css are generated import lists.
# Re-run with other --parts to switch. Without a path, uses the default profile;
# --all-profiles installs into every profile listed in profiles.ini instead.
# Also sets toolkit.legacyUserProfileCustomizations.stylesheets in user.js if needed.
# Offers to show this script first (and, after a get.sh update, what changed since the
# previous download), lists every change and asks before making it. -y/--yes skips the
# questions (needed when there is no terminal to ask on, e.g. in CI). PAGER is honoured.
# Works on Linux, macOS and Windows (Git Bash; not WSL, whose links Windows can't read).
# macOS: your terminal app needs Full Disk Access (System Settings > Privacy &
# Security > Full Disk Access) to read Firefox's profile under ~/Library.
set -euo pipefail
# The checkout or download root (holds chrome/ and installer/). -P: symlinks resolved, so
# it compares equal to readlink -f results below.
root=$(cd -P "$(dirname "$0")/.." && pwd -P)
# Exit 3: stopped before any profile changed (declined, no one to ask, or an error before
# the question), so get.sh puts back the download it just replaced. Errors after the yes
# keep their own code (1).
committed=
trap 'status=$?; [ -n "$committed" ] || [ "$status" -eq 0 ] || exit 3' EXIT
# Ctrl+C: a plain exit, so the EXIT trap's 3 counts (bash ignores an exit in the EXIT trap
# when a signal ends the script). get.sh then sees a normal exit and rolls back.
trap 'exit 130' INT

parts=all
all_profiles=
yes=
action=install_into
print_major=
while [ $# -gt 0 ]; do
  case $1 in
    --parts) parts=${2:-}; shift 2 || { echo "--parts needs a value" >&2; exit 1; } ;;
    --parts=*) parts=${1#*=}; shift ;;
    --all-profiles) all_profiles=1; shift ;;
    --uninstall) action=uninstall_from; shift ;;
    --print-firefox-major) print_major=1; shift ;;
    -y|--yes) yes=1; shift ;;
    -h|--help) sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "unknown option: $1" >&2; exit 1 ;;
    *) break ;;
  esac
done
case $parts in core|extended|all) ;; *) echo "--parts must be core, extended or all" >&2; exit 1 ;; esac
[ -z "$all_profiles" ] || [ $# -eq 0 ] || { echo "--all-profiles takes no profile path" >&2; exit 1; }
# The styles sit next to installer/ (checkout or download); without them the profile
# would get a dangling link.
if [ "$action" = install_into ] && [ ! -d "$root/chrome/classic" ]; then
  echo "not found: $root/chrome/classic (run install.sh from the installer/ folder of a checkout or download)" >&2
  exit 1
fi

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

# Which file turns browser.nova.enabled off (user.js wins over prefs.js), or nothing when
# it is on or left at its default (true). These styles are made for the Nova design.
nova_off_in() {
  local re='^[[:space:]]*user_pref\("browser\.nova\.enabled",[[:space:]]*(true|false)\)' f last
  for f in user.js prefs.js; do
    last=$(grep -Es "$re" "$1/$f" | tail -n 1 || true)
    [ -n "$last" ] || continue
    if printf '%s\n' "$last" | grep -Eq 'enabled",[[:space:]]*false'; then echo "$f"; fi
    return 0
  done
}

# Install the chosen parts into one profile directory.
install_into() {
  local profile=$1 target=$1/chrome backup header

  # Old installs symlinked the whole chrome/ dir to the repo: just drop that link.
  if [ -L "$target" ] && [ "$(readlink -f "$target")" = "$root/chrome" ]; then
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
  if [ "$(readlink -f "$target/classic" 2>/dev/null)" != "$root/chrome/classic" ]; then
    rm -rf "$target/classic"
    link_dir "$root/chrome/classic" "$target/classic"
  fi
  echo "linked $target/classic -> $root/chrome/classic"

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
  if [ -L "$target" ] && [ "$(readlink -f "$target")" = "$root/chrome" ]; then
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

pref=toolkit.legacyUserProfileCustomizations.stylesheets
# get.sh's download folder: uninstall removes it once no profile links into it any more.
data_dir="${XDG_DATA_HOME:-$HOME/.local/share}/classic-firefox"
is_download() { [ -d "$data_dir" ] && [ "$root" = "$(cd "$data_dir" && pwd -P)" ]; }

# What install_into would change in one profile, without changing anything.
plan_install() {
  local profile=$1 target=$1/chrome content=$1/chrome/userContent.css moved=  # moved: chrome/ is replaced
  if [ -L "$target" ] && [ "$(readlink -f "$target")" = "$root/chrome" ]; then
    echo "  - remove the old link chrome/ -> $root/chrome (from an older install)"
    moved=1
  elif { [ -e "$target" ] || [ -L "$target" ]; } && ! grep -qs 'GENERATED by install.sh' "$target/userChrome.css"; then
    echo "  - move your existing chrome/ to chrome.backup-<date> (restored on uninstall)"
    moved=1
  fi
  echo "  - link chrome/classic -> $root/chrome/classic"
  echo "  - write chrome/userChrome.css (parts: $parts)"
  if [ -z "$moved" ] && [ -e "$content" ] && ! grep -qs 'GENERATED by install.sh' "$content"; then
    echo "  - move your own chrome/userContent.css to userContent.css.backup-<date>"
  elif [ -z "$moved" ] && [ "$parts" = core ] && [ -e "$content" ]; then
    echo "  - remove the generated chrome/userContent.css (core needs none)"
  fi
  [ "$parts" = core ] || echo "  - write chrome/userContent.css"
  if stylesheets_enabled "$profile"; then
    echo "  - about:config $pref is already true: left as is"
  else
    echo "  - add user_pref(\"$pref\", true); to user.js"
    echo "    (sets about:config $pref = true; Firefox ignores userChrome.css without it)"
  fi
  case $(nova_off_in "$profile") in
    user.js)
      echo "  - note: user.js sets browser.nova.enabled to false. These styles are made for the"
      echo "    default design, so please remove that line from user.js, then reset the preference"
      echo "    to its default (true) in about:config. The installer does not change it." ;;
    prefs.js)
      echo "  - note: about:config browser.nova.enabled is false. These styles are made for the"
      echo "    default design, so please reset it to its default (true) in about:config."
      echo "    The installer does not change it." ;;
  esac
}

# What uninstall_from would change in one profile, without changing anything.
plan_uninstall() {
  local profile=$1 target=$1/chrome content=$1/chrome/userContent.css backup
  if [ -L "$target" ] && [ "$(readlink -f "$target")" = "$root/chrome" ]; then
    echo "  - remove the old link chrome/ -> $root/chrome (from an older install)"
  elif ! grep -qs 'GENERATED by install.sh' "$target/userChrome.css"; then
    echo "  - nothing installed by install.sh here: nothing to do"
    return 0
  else
    echo "  - remove the link chrome/classic (only the link: $root is not touched)"
    echo "  - remove the generated chrome/userChrome.css$(grep -qs 'GENERATED by install.sh' "$content" && echo ' and userContent.css')"
    backup=$(newest "$target"/userContent.css.backup-*)
    if [ -n "$backup" ] && { [ ! -e "$content" ] || grep -qs 'GENERATED by install.sh' "$content"; }; then
      echo "  - restore your userContent.css from chrome/${backup##*/}"
    fi
    echo "  - remove chrome/ if nothing else is left in it"
  fi
  backup=$(newest "$target".backup-*)
  [ -z "$backup" ] || echo "  - restore your earlier chrome/ from ${backup##*/} (if chrome/ is gone by then)"
  echo "  - about:config $pref is left as it is in user.js"
}

have_tty() { { : < /dev/tty; } 2>/dev/null; }

# Show a file on the terminal, page by page, saying how to get out of the viewer. less
# clears the screen, so it gets the keys as its prompt line (":" escaped for less).
# Ctrl+C belongs to the pager meanwhile (in less it only stops a search): a no-op trap,
# not an ignored signal, since an ignored INT would stay ignored in the pager too. A
# pager's exit status never matters (|| true): one hit by Ctrl+C while starting must not
# stop the installer under set -e.
page() {
  trap : INT
  {
    if [ -n "${PAGER:-}" ]; then
      echo "(showing it with $PAGER: quit that to continue)"
      # Unquoted: PAGER may carry options. cat only when it isn't installed, not when it
      # merely exits non-zero (vim -R quit with :cq).
      if command -v "${PAGER%% *}" >/dev/null; then $PAGER "$1" || true; else cat "$1"; fi
    elif command -v less >/dev/null; then
      echo "(space: next page, b: back, /: search, q: quit and continue)"
      less -Ps'space\: next page, b\: back, /\: search, q\: quit and continue' "$1" || true
    elif command -v more >/dev/null; then
      echo "(space: next page, Enter: next line, q: quit and continue)"
      more "$1" || true
    else
      cat "$1"
    fi
  } < /dev/tty > /dev/tty
  trap 'exit 130' INT
}

# Like yay: offer to read install.sh before it runs, and after get.sh replaced an earlier
# download (kept in .previous), what changed since then. After the view (or no), the plan
# and the real question follow.
review() {
  [ "$action" = install_into ] || return 0  # nothing to read before removing
  [ -z "$yes" ] && have_tty || return 0
  local prev=$root/.previous changes= answer
  if [ -d "$prev" ]; then
    changes=$(mktemp)
    if diff -ru -x .previous "$prev" "$root" > "$changes" 2>&1; then rm -f "$changes"; changes=; fi
  fi
  if [ -n "$changes" ]; then
    printf ':: View install.sh (y), or the changes since the last download (d)? [y/d/N] ' > /dev/tty
  else
    printf ':: View install.sh before it runs? [y/N] ' > /dev/tty
  fi
  read -r answer < /dev/tty || answer=
  case $answer in
    y|Y|yes|Yes|YES) page "$root/installer/install.sh" ;;
    d|D) [ -z "$changes" ] || page "$changes" ;;
  esac
  [ -z "$changes" ] || rm -f "$changes"
}

# Ask before changing anything (a no exits 3 through the EXIT trap). Reads /dev/tty: under "curl ... | bash" stdin is the script.
# $1 is the plan: shown on the terminal too when stdout isn't one (./install.sh > log),
# so the question never appears without it.
confirm() {
  [ -z "$yes" ] || return 0
  if ! have_tty; then
    echo "no terminal to ask on; nothing changed. Re-run with --yes to go ahead." >&2
    exit 1
  fi
  local answer=
  [ -t 1 ] || printf '%s\n' "$1" > /dev/tty
  if [ "$action" = install_into ]; then
    printf 'Install the Classic Firefox styles by applying the changes listed above? [y/N] ' > /dev/tty
  else
    printf 'Uninstall the Classic Firefox styles by applying the changes listed above? [y/N] ' > /dev/tty
  fi
  read -r answer < /dev/tty || true
  case $answer in
    y|Y|yes|Yes|YES) ;;
    *) echo "aborted; nothing changed."; exit 1 ;;
  esac
}

# The profiles to work on.
profiles=()  # no mapfile: macOS ships bash 3.2
failed=0
if [ -n "$all_profiles" ]; then
  while IFS= read -r profile; do
    if ls "$profile" >/dev/null 2>&1; then profiles+=("$profile")
    else echo "cannot read $profile; skipped" >&2; failed=1
    fi
  done < <(all_profile_dirs)
  [ ${#profiles[@]} -gt 0 ] || { echo "no Firefox profiles found" >&2; mac_note; exit 1; }
else
  profile=${1:-$(find_profile)} || { echo "no Firefox profile found; pass its path" >&2; mac_note; exit 1; }
  profile=$(to_unix "$profile")
  [ -d "$profile" ] || { echo "not a directory: $profile" >&2; mac_note; exit 1; }
  ls "$profile" >/dev/null 2>&1 || { echo "cannot read $profile" >&2; mac_note; exit 1; }
  profiles=("$profile")
fi

# --print-firefox-major: the major the profile last ran with, read from compatibility.ini
# (LastVersion=161.0_2026..., or 140.2.0esr_...). With several profiles (they share one
# download) the most recently used one decides (newest prefs.js, like the default profile
# choice): a profile nobody has opened for years keeps its old version. Nothing is written;
# a profile without a readable version is only mentioned.
if [ -n "$print_major" ]; then
  best= best_ref=
  for profile in "${profiles[@]}"; do
    major=$(tr -d '\r' < "$profile/compatibility.ini" 2>/dev/null | sed -n 's/^LastVersion=\([0-9][0-9]*\).*/\1/p' | head -n 1) || major=
    if [ -z "$major" ]; then echo "no Firefox version in $profile/compatibility.ini" >&2; continue; fi
    echo "Firefox $major in $profile" >&2
    ref=$profile/prefs.js
    [ -e "$ref" ] || ref=$profile/compatibility.ini
    if [ -z "$best" ] || [ "$ref" -nt "$best_ref" ]; then best=$major best_ref=$ref; fi
  done
  [ -z "$best" ] || echo "$best"
  committed=1
  exit 0
fi

# Show the plan, then ask.
show_plan() {
  if [ "$action" = install_into ]; then
    echo "Classic Firefox will install (parts: $parts) into:"
  else
    echo "Classic Firefox will uninstall from:"
  fi
  for profile in "${profiles[@]}"; do
    echo "== $profile"
    if [ "$action" = install_into ]; then plan_install "$profile"; else plan_uninstall "$profile"; fi
  done
  if [ "$action" = uninstall_from ] && is_download; then
    echo "Then $root (the downloaded files) is removed once no profile uses it."
  fi
  echo "Firefox needs a restart afterwards."
  if [ -z "$all_profiles" ]; then
    echo "Not the profile you use? Compare with the Root Directory of the profile in use"
    echo "in about:profiles; if it differs, answer n and pass that path instead."
  fi
}
review
plan=$(show_plan)
printf '%s\n' "$plan"
confirm "$plan"
committed=1

for profile in "${profiles[@]}"; do
  [ ${#profiles[@]} -eq 1 ] || echo "== $profile"
  $action "$profile"
done
[ $failed -eq 0 ] || mac_note
if [ "$action" = uninstall_from ] && is_download; then
  in_use=
  while IFS= read -r profile; do
    [ "$(readlink -f "$profile/chrome/classic" 2>/dev/null)" = "$root/chrome/classic" ] && in_use=$profile
  done < <(all_profile_dirs)
  if [ -n "$in_use" ]; then
    echo "kept $root: still used by $in_use"
  else
    rm -rf "$root"
    echo "removed the downloaded files in $root"
  fi
fi
echo "Restart Firefox to apply."
