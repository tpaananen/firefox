#!/usr/bin/env bash
# Tests for install.sh, uninstall.sh and get.sh. Runs on Linux, macOS (bash 3.2) and
# Windows (Git Bash):  bash installer/tests/test-install.sh     (KEEP=1 keeps the temp dir)
# Builds a fake GitHub archive (firefox-main/...) from the working tree and runs every
# scenario in a throwaway HOME/APPDATA, so real Firefox profiles are never touched.
# The scripts run under the same bash as this file ("$BASH"), so /bin/bash on macOS
# tests bash 3.2.
set -u

repo=$(cd "$(dirname "$0")/../.." && pwd -P)
work=$(cd "$(mktemp -d)" && pwd -P)  # -P: macOS's /var is a symlink to /private/var
if [ -n "${KEEP:-}" ]; then echo "keeping $work"; else trap 'rm -rf "$work"' EXIT; fi
case $(uname -s) in MINGW*|MSYS*|CYGWIN*) windows=1 ;; *) windows= ;; esac

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
not_ok() { fail=$((fail + 1)); echo "FAIL $1"; [ -z "${2:-}" ] || sed 's/^/     | /' "$2"; }
# check "description" command...: passes when the command succeeds.
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else not_ok "$d"; fi; }
has() { grep -q -- "$2" "$1" 2>/dev/null; }
lacks() { ! grep -q -- "$2" "$1" 2>/dev/null; }
links_to() { [ "$(readlink -f "$1" 2>/dev/null)" = "$2" ]; }
count() { grep -c -- "$2" "$1" 2>/dev/null || true; }
skip() { echo "skip $1"; }

# --- fake archives ----------------------------------------------------------------
# Like GitHub's tarball: one top folder. reference/ is a stand-in, to check that get.sh
# leaves it out.
stage=$work/stage/firefox-main
mkdir -p "$stage/reference/161"
mkdir -p "$stage/installer"
cp "$repo/installer/install.sh" "$repo/installer/uninstall.sh" "$stage/installer/"
cp -R "$repo/chrome" "$stage/chrome"
echo '/* snapshot */' > "$stage/reference/161/full_example.css"
tar -czf "$work/full.tar.gz" -C "$work/stage" firefox-main
mkdir -p "$work/stage-old"
cp -R "$stage" "$work/stage-old/firefox-main"
rm "$work/stage-old/firefox-main/installer/uninstall.sh"
tar -czf "$work/old.tar.gz" -C "$work/stage-old" firefox-main
# A newer version: one changed line, for the "changes since the last download" view.
mkdir -p "$work/stage-v2"
cp -R "$stage" "$work/stage-v2/firefox-main"
echo '/* changed in v2 */' >> "$work/stage-v2/firefox-main/chrome/classic/core.css"
tar -czf "$work/v2.tar.gz" -C "$work/stage-v2" firefox-main
classic_files=$(find "$stage/chrome/classic" -type f | wc -l)

# A clone-style copy for scenarios that run install.sh directly (never the real repo,
# so a bug can't damage the working tree).
clone=$work/clone
cp -R "$stage" "$clone"

# --- sandbox ------------------------------------------------------------------------
# new_home NAME: a fresh HOME with profiles a (default) and b in profiles.ini.
new_home() {
  local h=$work/$1
  mkdir -p "$h/.mozilla/firefox/a" "$h/.mozilla/firefox/b"
  printf '[Profile0]\nName=a\nIsRelative=1\nPath=a\nDefault=1\n\n[Profile1]\nName=b\nIsRelative=1\nPath=b\n' \
    > "$h/.mozilla/firefox/profiles.ini"
  export HOME=$h APPDATA=$h/AppData/Roaming LOCALAPPDATA=$h/AppData/Local
  unset XDG_DATA_HOME
  ff=$h/.mozilla/firefox
  dest=$h/.local/share/classic-firefox
}
# run SCRIPT ARGS...: with --yes (get.sh and uninstall.sh pass it on); output in $work/out.txt.
run() { local script=$1; shift; "$BASH" "$script" --yes "$@" > "$work/out.txt" 2>&1; }
# run_no_tty SCRIPT ARGS...: without --yes and without a terminal to ask on.
run_no_tty() { setsid -w "$BASH" "$@" < /dev/null > "$work/out.txt" 2>&1; }
# run_answers "LINE1|LINE2|..." SCRIPT ARGS...: without --yes, the lines typed on a
# (pseudo) terminal, one per question.
run_answers() {
  local cmd
  cmd=$(printf '%q ' "$BASH" "${@:2}")
  printf '%s\n' "$1" | tr '|' '\n' | PAGER=${TEST_PAGER:-cat} script -qec "$cmd" /dev/null > "$work/out.txt" 2>&1
}
# run_keys KEYS SCRIPT ARGS...: KEYS is a shell snippet printing keystrokes; it waits for
# each prompt with wait_for, so each key reaches the question it is meant for (\003 is
# Ctrl+C). PAGER is cat unless TEST_PAGER is set (empty: the installer picks less). The
# command under script traps INT itself: script's shell gets the Ctrl+C too and would
# otherwise die before the result is written.
run_keys() {
  local cmd
  cmd="trap : INT; $(printf '%q ' "$BASH" "${@:2}")"
  : > "$work/out.txt"  # before the key side starts reading it
  eval "$1" | PAGER=${TEST_PAGER-cat} script -qec "$cmd" /dev/null > "$work/out.txt" 2>&1
}
# wait_for TEXT: until TEXT shows in out.txt (10 s at most), for run_keys key scripts.
wait_for() {
  local i=0
  until grep -q -- "$1" "$work/out.txt" 2>/dev/null || [ $i -ge 50 ]; do sleep 0.2; i=$((i + 1)); done
}
# run_answer ANSWER SCRIPT ARGS...: no to "view install.sh?", then ANSWER to "Install ... ?".
run_answer() { run_answers "|$1" "${@:2}"; }
has_setsid() { command -v setsid >/dev/null; }
has_pty() { script --version 2>/dev/null | grep -q util-linux; }  # BSD script differs
pref_line='user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);'

echo "== get.sh: install into every profile, then update"
new_home s1
export CLASSIC_FIREFOX_ARCHIVE=$work/full.tar.gz
if run "$repo/installer/get.sh" --all-profiles; then ok "get.sh exits 0"; else not_ok "get.sh exits 0" "$work/out.txt"; fi
check "download folder has install.sh" test -f "$dest/installer/install.sh"
check "download folder has uninstall.sh" test -f "$dest/installer/uninstall.sh"
check "download folder has chrome/classic" test -d "$dest/chrome/classic"
check "download folder has no reference/" test ! -e "$dest/reference"
for p in a b; do
  check "profile $p: classic links to the download" links_to "$ff/$p/chrome/classic" "$dest/chrome/classic"
  check "profile $p: userChrome.css is generated" has "$ff/$p/chrome/userChrome.css" 'GENERATED by install.sh'
  check "profile $p: userContent.css is generated" has "$ff/$p/chrome/userContent.css" 'GENERATED by install.sh'
  check "profile $p: user.js enables stylesheets" has "$ff/$p/user.js" "$pref_line"
done
run "$repo/installer/get.sh" --all-profiles
check "second run (update) exits 0" grep -q 'Restart Firefox' "$work/out.txt"
check "update: link still valid" links_to "$ff/a/chrome/classic" "$dest/chrome/classic"
check "update: user.js line not duplicated" test "$(count "$ff/a/user.js" stylesheets)" = 1

echo "== uninstall.sh: the shared download stays until the last profile is gone"
run "$dest/installer/uninstall.sh"
check "uninstall default profile: link removed" test ! -e "$ff/a/chrome"
check "uninstall default profile: download kept" has "$work/out.txt" 'still used by'
check "download folder still there" test -f "$dest/installer/install.sh"
run "$dest/installer/uninstall.sh" "$ff/b"
check "uninstall last profile: download removed" test ! -e "$dest"
check "uninstall last profile: chrome/ gone" test ! -e "$ff/b/chrome"

echo "== HOME reached through a symlink"
if [ -n "$windows" ]; then
  skip "symlinked HOME (Git Bash symlinks are copies or junctions)"
else
  new_home s2-real
  ln -s "$work/s2-real" "$work/s2"
  export HOME=$work/s2 APPDATA=$work/s2/AppData/Roaming LOCALAPPDATA=$work/s2/AppData/Local
  ff=$HOME/.mozilla/firefox dest=$HOME/.local/share/classic-firefox
  run "$repo/installer/get.sh" --all-profiles
  run "$dest/installer/uninstall.sh" "$ff/a"
  check "symlinked HOME: download kept while b uses it" has "$work/out.txt" 'still used by'
  run "$dest/installer/uninstall.sh" "$ff/b"
  check "symlinked HOME: download removed after b" test ! -e "$work/s2-real/.local/share/classic-firefox"
fi

echo "== get.sh with an archive that has no uninstall.sh"
new_home s3
export CLASSIC_FIREFOX_ARCHIVE=$work/old.tar.gz
if run "$repo/installer/get.sh"; then ok "get.sh exits 0"; else not_ok "get.sh exits 0" "$work/out.txt"; fi
check "installed without uninstall.sh" test ! -e "$dest/installer/uninstall.sh"
check "profile a linked" links_to "$ff/a/chrome/classic" "$dest/chrome/classic"
export CLASSIC_FIREFOX_ARCHIVE=$work/full.tar.gz

echo "== get.sh with an empty download folder"
new_home s12
mkdir -p "$dest"
if run "$repo/installer/get.sh"; then ok "empty download folder: get.sh exits 0"; else not_ok "empty download folder: get.sh exits 0" "$work/out.txt"; fi
check "empty download folder: installed" links_to "$ff/a/chrome/classic" "$dest/chrome/classic"

echo "== get.sh with an archive in the old layout (no installer/)"
new_home s19
mkdir -p "$work/stage-flat/firefox-main"
cp "$repo/installer/install.sh" "$work/stage-flat/firefox-main/"
cp -R "$repo/chrome" "$work/stage-flat/firefox-main/chrome"
tar -czf "$work/flat.tar.gz" -C "$work/stage-flat" firefox-main
export CLASSIC_FIREFOX_ARCHIVE=$work/flat.tar.gz
if run "$repo/installer/get.sh"; then not_ok "old layout: exits non-zero" "$work/out.txt"; else ok "old layout: exits non-zero"; fi
check "old layout: says why" has "$work/out.txt" 'archive is missing installer/install.sh'
check "old layout: nothing downloaded" test ! -e "$dest"
check "old layout: profile untouched" test ! -e "$ff/a/chrome"
export CLASSIC_FIREFOX_ARCHIVE=$work/full.tar.gz

echo "== root get.sh (the old one-line URL) forwards to installer/get.sh"
new_home s20
# A fake curl: no network in tests. It serves installer/get.sh for the latest release's URL.
mkdir -p "$work/fakecurl"
printf '#!/bin/sh\nfor a; do url=$a; done\ncase $url in */releases/latest/download/get.sh) exec cat '"'%s'"' ;; esac\necho "curl: (22) 404: $url" >&2; exit 22\n' \
  "$repo/installer/get.sh" > "$work/fakecurl/curl"
chmod +x "$work/fakecurl/curl"
if PATH=$work/fakecurl:$PATH run "$repo/get.sh" --parts core; then ok "root get.sh: exits 0"; else not_ok "root get.sh: exits 0" "$work/out.txt"; fi
check "root get.sh: installed" links_to "$ff/a/chrome/classic" "$dest/chrome/classic"
check "root get.sh: options passed on (core only)" test ! -e "$ff/a/chrome/userContent.css"
printf '#!/bin/sh\necho "curl: (22) 404" >&2; exit 22\n' > "$work/fakecurl/curl"
new_home s21
if PATH=$work/fakecurl:$PATH run "$repo/get.sh"; then not_ok "root get.sh, download fails: exits non-zero" "$work/out.txt"; else ok "root get.sh, download fails: exits non-zero"; fi
check "root get.sh, download fails: says so" has "$work/out.txt" 'could not download'

echo "== release build: tools/build-release.sh, then the baked get.sh"
if ! command -v git >/dev/null; then
  skip "release build (needs git)"
else
  # A throwaway repository with the working tree committed (so uncommitted work is tested).
  rel=$work/relrepo
  mkdir -p "$rel"
  (cd "$repo" && git ls-files -co --exclude-standard) | while IFS= read -r f; do
    [ -f "$repo/$f" ] || continue
    mkdir -p "$rel/$(dirname "$f")"; cp -p "$repo/$f" "$rel/$f"
  done
  mkdir -p "$rel/reference/161"; echo '/* snapshot */' > "$rel/reference/161/full_example.css"
  (cd "$rel" && git init -q -b main && git add -A && git -c user.email=t@t -c user.name=t commit -qm test)
  if "$BASH" "$rel/tools/build-release.sh" v1.2.3 "$work/rel-out" > "$work/out.txt" 2>&1; then ok "build-release.sh exits 0"; else not_ok "build-release.sh exits 0" "$work/out.txt"; fi
  for f in classic-firefox.tar.gz classic-firefox.zip get.sh get.ps1 SHA256SUMS; do check "build: $f exists" test -s "$work/rel-out/$f"; done
  list=$work/rel-list.txt
  tar -tzf "$work/rel-out/classic-firefox.tar.gz" > "$list"
  check "archive has install.sh" has "$list" '^classic-firefox/installer/install.sh$'
  check "archive has chrome/classic" has "$list" '^classic-firefox/chrome/classic/core.css$'
  check "archive has no reference/" lacks "$list" 'reference/'
  check "archive has no installer/tests" lacks "$list" 'installer/tests'
  for f in get.sh get.ps1; do
    check "$f: tag baked in" has "$work/rel-out/$f" 'v1\.2\.3'
    check "$f: no placeholder left" lacks "$work/rel-out/$f" '@\(VERSION\|SHA256_TGZ\|SHA256_ZIP\)@'
  done
  check "an unknown tag is refused" test "$("$BASH" "$rel/tools/build-release.sh" 1.2 "$work/x" >/dev/null 2>&1; echo $?)" = 2

  # The baked get.sh against a fake curl that serves only this release's archive.
  new_home s30
  unset CLASSIC_FIREFOX_ARCHIVE
  mkdir -p "$work/relcurl"
  printf '#!/bin/sh\necho "$2" >> '"'%s'"'\ncase $2 in */releases/download/v1.2.3/classic-firefox.tar.gz) cp '"'%s'"' "$4"; exit 0 ;; */releases/latest/download/get.sh) exec cat '"'%s'"' ;; esac\necho "curl: (22) 404: $2" >&2; exit 22\n' \
    "$work/relcurl/urls" "$work/rel-out/classic-firefox.tar.gz" "$work/rel-out/get.sh" > "$work/relcurl/curl"
  chmod +x "$work/relcurl/curl"
  if PATH=$work/relcurl:$PATH run "$work/rel-out/get.sh"; then ok "release get.sh: exits 0"; else not_ok "release get.sh: exits 0" "$work/out.txt"; fi
  check "release get.sh: fetched its own tag's archive" has "$work/relcurl/urls" 'releases/download/v1\.2\.3/classic-firefox\.tar\.gz'
  check "release get.sh: installed" links_to "$ff/a/chrome/classic" "$dest/chrome/classic"

  echo "== release get.sh with a wrong checksum installs nothing"
  new_home s31
  sed 's/sha256=[0-9a-f]\{8\}/sha256=00000000/' "$work/rel-out/get.sh" > "$work/bad-get.sh"
  if PATH=$work/relcurl:$PATH run "$work/bad-get.sh"; then not_ok "bad checksum: exits non-zero" "$work/out.txt"; else ok "bad checksum: exits non-zero"; fi
  check "bad checksum: says so" has "$work/out.txt" 'checksum mismatch'
  check "bad checksum: nothing downloaded" test ! -e "$dest"
  check "bad checksum: profile untouched" test ! -e "$ff/a/chrome"

  echo "== get.sh straight from the repository (the old main URL) hands over to the latest release"
  new_home s32
  if PATH=$work/relcurl:$PATH run "$repo/installer/get.sh" --parts core; then ok "unreleased get.sh: exits 0"; else not_ok "unreleased get.sh: exits 0" "$work/out.txt"; fi
  check "unreleased get.sh: says what it does" has "$work/out.txt" 'not a release copy'
  check "unreleased get.sh: installed from the release" links_to "$ff/a/chrome/classic" "$dest/chrome/classic"
  check "unreleased get.sh: options passed on (core only)" test ! -e "$ff/a/chrome/userContent.css"
  new_home s34
  printf '#!/bin/sh\necho "curl: (22) 404" >&2; exit 22\n' > "$work/fakecurl/curl"
  if PATH=$work/fakecurl:$PATH run "$repo/installer/get.sh"; then not_ok "unreleased get.sh, no release: exits non-zero" "$work/out.txt"; else ok "unreleased get.sh, no release: exits non-zero"; fi
  check "unreleased get.sh, no release: says so" has "$work/out.txt" 'could not download'
  check "unreleased get.sh, no release: profile untouched" test ! -e "$ff/a/chrome"

  echo "== CLASSIC_FIREFOX_SHA256 checks an overridden archive"
  new_home s33
  export CLASSIC_FIREFOX_ARCHIVE=$work/full.tar.gz
  if CLASSIC_FIREFOX_SHA256=0000 run "$repo/installer/get.sh"; then not_ok "override with a wrong hash: exits non-zero" "$work/out.txt"; else ok "override with a wrong hash: exits non-zero"; fi
  check "override with a wrong hash: refused" has "$work/out.txt" 'checksum mismatch'
  check "override with a wrong hash: nothing downloaded" test ! -e "$dest"
  if command -v sha256sum >/dev/null; then good=$(sha256sum "$work/full.tar.gz" | cut -d' ' -f1); else good=$(shasum -a 256 "$work/full.tar.gz" | cut -d' ' -f1); fi
  CLASSIC_FIREFOX_SHA256=$(printf %s "$good" | tr 'a-f' 'A-F') run "$repo/installer/get.sh"
  check "override with the right hash in capitals: installed" links_to "$ff/a/chrome/classic" "$dest/chrome/classic"
fi
export CLASSIC_FIREFOX_ARCHIVE=$work/full.tar.gz

echo "== install.sh --print-firefox-major"
new_home s40
pfm() { "$BASH" "$clone/installer/install.sh" --print-firefox-major "$@" 2>"$work/err.txt"; }
printf '[Compatibility]\nLastVersion=161.0_20261125061307/20261125061307\n' > "$ff/a/compatibility.ini"
check "normal version: the major" test "$(pfm)" = 161
printf '[Compatibility]\r\nLastVersion=163.0.2_2026\r\n' > "$ff/a/compatibility.ini"
check "CRLF file: the major" test "$(pfm)" = 163
printf 'LastVersion=140.2.0esr_2026\n' > "$ff/a/compatibility.ini"
check "ESR version: the major" test "$(pfm)" = 140
printf 'LastVersion=banana\n' > "$ff/a/compatibility.ini"
check "garbage: nothing printed" test -z "$(pfm)"
rm "$ff/a/compatibility.ini"
check "no compatibility.ini: nothing printed, exit 0" test -z "$(pfm)"
printf 'LastVersion=163.0_1/1\n' > "$ff/a/compatibility.ini"; printf 'LastVersion=158.0_1/1\n' > "$ff/b/compatibility.ini"
# several profiles: the most recently used one (newest prefs.js) decides
touch -t 202601010000 "$ff/a/prefs.js"; touch "$ff/b/prefs.js"
check "--all-profiles: the most recently used profile decides (b)" test "$(pfm --all-profiles)" = 158
touch -t 202601010000 "$ff/b/prefs.js"; touch "$ff/a/prefs.js"
check "--all-profiles: the most recently used profile decides (a)" test "$(pfm --all-profiles)" = 163
printf 'LastVersion=120.0_1/1\n' > "$ff/a/compatibility.ini"; printf 'LastVersion=161.0_1/1\n' > "$ff/b/compatibility.ini"
touch -t 202001010000 "$ff/a/prefs.js"; touch "$ff/b/prefs.js"
check "--all-profiles: a stale old profile doesn't decide" test "$(pfm --all-profiles)" = 161
rm -f "$ff/a/compatibility.ini"; touch "$ff/a/prefs.js"
check "--all-profiles: a profile without a version is skipped" test "$(pfm --all-profiles)" = 161
printf 'LastVersion=163.0_1/1\n' > "$ff/a/compatibility.ini"; rm -f "$ff/a/prefs.js" "$ff/b/prefs.js"
check "a profile path picks that profile" test "$(pfm "$ff/a")" = 163
printf 'x\n' > "$work/before.txt"; find "$HOME" -type f | sort > "$work/before.txt"
pfm --all-profiles >/dev/null; find "$HOME" -type f | sort > "$work/after.txt"
check "read-only: no file created" cmp -s "$work/before.txt" "$work/after.txt"
check "read-only: no chrome/ or user.js" test ! -e "$ff/a/chrome" -a ! -e "$ff/a/user.js"

echo "== matching the release to the profile's Firefox"
if ! command -v git >/dev/null; then
  skip "matching (needs git)"
else
  m=$work/m
  for t in v161.0.0 v161.1.0 v163.0.0; do git -C "$rel" tag "$t" 2>/dev/null; done
  for t in v161.0.0 v161.1.0 v163.0.0; do "$BASH" "$rel/tools/build-release.sh" "$t" "$m/$t" >/dev/null 2>&1; done
  git -C "$rel" tag v163.1.0-preview.1
  "$BASH" "$rel/tools/build-release.sh" v163.1.0-preview.1 "$m/v163.1.0-preview.1" >/dev/null 2>&1
  check "v161.0.0 knows only itself" has "$m/v161.0.0/get.sh" 'releases="v161.0.0"'
  check "v163.0.0 knows every release up to itself" has "$m/v163.0.0/get.sh" 'releases="v161.0.0 v161.1.0 v163.0.0"'
  check "a preview's list holds the stable releases, not itself" has "$m/v163.1.0-preview.1/get.sh" 'releases="v161.0.0 v161.1.0 v163.0.0"'
  # A fake curl: serves each release's archive and get.sh by URL (and "latest" = v163.0.0).
  mkdir -p "$work/mcurl"
  cat > "$work/mcurl/curl" <<'FAKECURL'
#!/bin/sh
url=$2 out=$4
echo "$url" >> "$MURLS"
case $url in
  */releases/latest/download/get.sh) f=$M/v163.0.0/get.sh ;;
  */releases/download/*/get.sh) t=${url%/get.sh}; f=$M/${t##*/}/get.sh ;;
  */releases/download/*/classic-firefox.tar.gz) t=${url%/classic-firefox.tar.gz}; f=$M/${t##*/}/classic-firefox.tar.gz ;;
  *) echo "curl: (22) 404: $url" >&2; exit 22 ;;
esac
[ -f "$f" ] || { echo "curl: (22) 404: $url" >&2; exit 22; }
if [ -n "$out" ]; then cp "$f" "$out"; else cat "$f"; fi
FAKECURL
  chmod +x "$work/mcurl/curl"
  unset CLASSIC_FIREFOX_ARCHIVE
  export M=$m MURLS=$work/murls.txt
  # mrun SCRIPT ARGS...: FF versions are set by the caller in $ff/a (and $ff/b)
  mrun() { : > "$MURLS"; PATH=$work/mcurl:$PATH run "$@"; }
  setff() { printf '[Compatibility]\nLastVersion=%s.0_20261125/20261125\n' "$2" > "$ff/$1/compatibility.ini"; }
  latest=$m/v163.0.0/get.sh
  for pair in "161 v161.1.0" "162 v161.1.0" "163 v163.0.0" "170 v163.0.0"; do
    set -- $pair
    new_home "s5-$1"; setff a "$1"
    if mrun "$latest"; then ok "Firefox $1: exits 0"; else not_ok "Firefox $1: exits 0" "$work/out.txt"; fi
    check "Firefox $1: installs $2" has "$work/out.txt" "Firefox $1 detected: installing $2 "
    check "Firefox $1: downloaded $2's archive" has "$MURLS" "releases/download/$2/classic-firefox.tar.gz"
    check "Firefox $1: profile linked" links_to "$ff/a/chrome/classic" "$dest/chrome/classic"
  done
  check "Firefox 162: no archive of the newer release kept" test ! -e "$dest/v163.0.0"
  new_home s5-158; setff a 158
  if mrun "$latest"; then ok "Firefox 158 (below the oldest release): exits 0"; else not_ok "Firefox 158: exits 0" "$work/out.txt"; fi
  check "Firefox 158: warns and installs the oldest release" has "$work/out.txt" 'older than the oldest release'
  check "Firefox 158: downloaded v161.0.0" has "$MURLS" 'releases/download/v161.0.0/classic-firefox.tar.gz'
  new_home s5-156; setff a 156
  if mrun "$latest"; then not_ok "Firefox 156: refused" "$work/out.txt"; else ok "Firefox 156: refused"; fi
  check "Firefox 156: says why" has "$work/out.txt" 'too old'
  check "Firefox 156: nothing installed" test ! -e "$dest"
  check "Firefox 156: profile untouched" test ! -e "$ff/a/chrome" -a ! -e "$ff/a/user.js"
  new_home s5-unknown
  if mrun "$latest"; then ok "unknown Firefox: exits 0"; else not_ok "unknown Firefox: exits 0" "$work/out.txt"; fi
  check "unknown Firefox: warns" has "$work/out.txt" 'could not tell which Firefox'
  check "unknown Firefox: installs the script's own release" has "$MURLS" 'releases/download/v163.0.0/classic-firefox.tar.gz'
  new_home s5-two; setff a 163; setff b 161
  touch -t 202601010000 "$ff/a/prefs.js"; touch "$ff/b/prefs.js"
  if mrun "$latest" --all-profiles; then ok "two profiles: exits 0"; else not_ok "two profiles: exits 0" "$work/out.txt"; fi
  check "two profiles: the most recently used decides" has "$work/out.txt" 'Firefox 161 detected: installing v161.1.0'

  new_home s5-stale; setff a 120; setff b 161
  touch -t 202001010000 "$ff/a/prefs.js"; touch "$ff/b/prefs.js"
  if mrun "$latest" --all-profiles; then ok "a profile unused since Firefox 120: exits 0"; else not_ok "stale profile: exits 0" "$work/out.txt"; fi
  check "a stale profile doesn't refuse the install" has "$work/out.txt" 'Firefox 161 detected: installing v161.1.0'
  check "a stale profile: both profiles linked" test -L "$ff/a/chrome/classic" -a -L "$ff/b/chrome/classic"

  echo "== the release list comes from published releases when RELEASES is set"
  RELEASES="v161.0.0 v163.0.0" "$BASH" "$rel/tools/build-release.sh" v163.0.0 "$m-pub" >/dev/null 2>&1
  check "unpublished v161.1.0 is left out" has "$m-pub/get.sh" 'releases="v161.0.0 v163.0.0"'
  RELEASES="" "$BASH" "$rel/tools/build-release.sh" v163.0.0 "$m-pub2" >/dev/null 2>&1
  check "no published releases: just the new tag" has "$m-pub2/get.sh" 'releases="v163.0.0"'
  RELEASES="v161.0.0" "$BASH" "$rel/tools/build-release.sh" v163.0.0 "$m-pub3" >/dev/null 2>&1
  check "the tag being released is added" has "$m-pub3/get.sh" 'releases="v161.0.0 v163.0.0"'

  echo "== --version"
  new_home s5-v1; setff a 156
  if mrun "$latest" --version v161.0.0; then ok "--version beats the Firefox check: exits 0"; else not_ok "--version: exits 0" "$work/out.txt"; fi
  check "--version: installed that release" has "$MURLS" 'releases/download/v161.0.0/classic-firefox.tar.gz'
  check "--version: the profile is linked" links_to "$ff/a/chrome/classic" "$dest/chrome/classic"
  check "--version: no matching message" lacks "$work/out.txt" 'detected'
  new_home s5-v2; setff a 161
  mrun "$latest" --version=161.0.0
  check "--version=161.0.0 (no v) works" has "$MURLS" 'releases/download/v161.0.0/classic-firefox.tar.gz'
  new_home s5-v3
  if mrun "$latest" --version v999.0.0; then not_ok "--version of a missing release: refused" "$work/out.txt"; else ok "--version of a missing release: refused"; fi
  check "--version of a missing release: says so" has "$work/out.txt" 'no release v999.0.0'
  check "--version of a missing release: nothing installed" test ! -e "$dest" -a ! -e "$ff/a/chrome"
  if mrun "$latest" --version banana; then not_ok "--version banana: refused" "$work/out.txt"; else ok "--version banana: refused"; fi
  check "--version banana: says so" has "$work/out.txt" 'is not a version'
  new_home s5-v4; setff a 161
  mrun "$latest" --version v163.1.0-preview.1
  check "--version installs a preview" has "$MURLS" 'releases/download/v163.1.0-preview.1/classic-firefox.tar.gz'
  new_home s5-p; setff a 161
  mrun "$m/v163.1.0-preview.1/get.sh"
  check "a preview's own script installs itself, no matching" has "$MURLS" 'releases/download/v163.1.0-preview.1/classic-firefox.tar.gz'
  check "a preview's own script: no detection message" lacks "$work/out.txt" 'detected'
  new_home s5-ov; setff a 156
  CLASSIC_FIREFOX_ARCHIVE=$work/full.tar.gz mrun "$latest" --version v161.0.0
  check "an archive override ignores --version and matching" has "$work/out.txt" 'downloading '"$work/full.tar.gz"
  unset M MURLS
fi
export CLASSIC_FIREFOX_ARCHIVE=$work/full.tar.gz

echo "== install.sh without chrome/ next to its installer/ folder"
new_home s22
mkdir -p "$work/lone/installer"
cp "$repo/installer/install.sh" "$work/lone/installer/"
run "$work/lone/installer/install.sh" "$ff/a"
code=$?
if [ "$code" -eq 3 ]; then ok "no chrome/: exit code 3"; else not_ok "no chrome/: exit code 3, got $code" "$work/out.txt"; fi
check "no chrome/: says why" has "$work/out.txt" "not found: $work/lone/chrome/classic"
check "no chrome/: profile untouched" test ! -e "$ff/a/chrome"
check "no chrome/: no dangling link" test ! -L "$ff/a/chrome/classic"
check "no chrome/: user.js untouched" test ! -e "$ff/a/user.js"

echo "== stopping before the question puts back the earlier download"
new_home s15
run "$repo/installer/get.sh"
export CLASSIC_FIREFOX_ARCHIVE=$work/v2.tar.gz
for args in "$work/no-such-profile" "--part core"; do
  # shellcheck disable=SC2086  # $args is meant to split
  if run "$repo/installer/get.sh" $args; then not_ok "get.sh $args: exits non-zero" "$work/out.txt"; else ok "get.sh $args: exits non-zero"; fi
  check "get.sh $args: earlier version back" lacks "$dest/chrome/classic/core.css" 'changed in v2'
  check "get.sh $args: says so" has "$work/out.txt" 'kept the earlier download'
done
# The rollback's own move fails: the new version stays in place, never a missing folder.
mkdir -p "$work/fakebin"
printf '#!/bin/sh\ncase $1 in */.previous) echo "mv: locked" >&2; exit 1 ;; esac\nexec /bin/mv "$@"\n' > "$work/fakebin/mv"
chmod +x "$work/fakebin/mv"
PATH=$work/fakebin:$PATH run "$repo/installer/get.sh" "$work/no-such-profile"
check "failed rollback: download folder still there" test -f "$dest/chrome/classic/core.css"
check "failed rollback: it is the new version" has "$dest/chrome/classic/core.css" 'changed in v2'
check "failed rollback: says so" has "$work/out.txt" 'the new version is still in'
check "failed rollback: no .declined left" test ! -e "$dest.declined"
check "failed rollback: profile link still resolves" test -f "$ff/a/chrome/classic/core.css"
new_home s16
run "$repo/installer/get.sh" "$work/no-such-profile"
check "first download, missing profile: download removed" test ! -e "$dest"
export CLASSIC_FIREFOX_ARCHIVE=$work/full.tar.gz
run "$clone/installer/install.sh" --part core
code=$?
if [ "$code" -eq 3 ]; then ok "install.sh --part core: exit code 3"; else not_ok "install.sh --part core: exit code 3, got $code" "$work/out.txt"; fi
if [ -n "$windows" ] || [ "$(id -u)" = 0 ]; then
  skip "error after the yes (needs a read-only directory)"
else
  p=$work/s16/read-only
  mkdir -p "$p"
  chmod a-w "$p"
  run "$clone/installer/install.sh" --parts core "$p"
  code=$?
  chmod u+w "$p"
  if [ "$code" -eq 1 ]; then ok "error after the yes: exit code 1"; else not_ok "error after the yes: exit code 1, got $code" "$work/out.txt"; fi
fi

echo "== --parts"
new_home s4
for parts in core extended all; do
  p=$work/s4/parts-$parts
  mkdir -p "$p"
  run "$clone/installer/install.sh" --parts "$parts" "$p"
  uc=$p/chrome/userChrome.css
  case $parts in
    core)
      check "core: imports core.css" has "$uc" 'classic/core.css'
      check "core: no extended.css" lacks "$uc" 'classic/extended.css'
      check "core: no userContent.css" test ! -e "$p/chrome/userContent.css" ;;
    extended)
      check "extended: no core.css" lacks "$uc" 'classic/core.css'
      check "extended: imports extended.css" has "$uc" 'classic/extended.css'
      check "extended: userContent.css written" test -f "$p/chrome/userContent.css" ;;
    all)
      check "all: imports core.css" has "$uc" 'classic/core.css'
      check "all: imports extended.css" has "$uc" 'classic/extended.css'
      check "all: userContent.css written" test -f "$p/chrome/userContent.css" ;;
  esac
  run "$clone/installer/install.sh" --uninstall "$p"
  check "$parts: uninstall leaves only user.js" test "$(ls -A "$p")" = user.js
done
p=$work/s4/switch
mkdir -p "$p"
run "$clone/installer/install.sh" --parts all "$p"
run "$clone/installer/install.sh" --parts core "$p"
check "switching all -> core removes userContent.css" test ! -e "$p/chrome/userContent.css"

echo "== backups are made and restored"
new_home s5
p=$work/s5/own-chrome
mkdir -p "$p/chrome"
echo '/* mine */' > "$p/chrome/userChrome.css"
run "$clone/installer/install.sh" "$p"
check "own chrome/ moved to a backup" sh -c "ls -d '$p'/chrome.backup-* >/dev/null"
run "$clone/installer/install.sh" --uninstall "$p"
check "own chrome/ restored" has "$p/chrome/userChrome.css" '/\* mine \*/'
check "no backup left over" sh -c "! ls -d '$p'/chrome.backup-* 2>/dev/null"
p=$work/s5/own-content
mkdir -p "$p"
run "$clone/installer/install.sh" --parts core "$p"
echo '/* my content */' > "$p/chrome/userContent.css"
run "$clone/installer/install.sh" --parts all "$p"
check "own userContent.css backed up" sh -c "ls '$p'/chrome/userContent.css.backup-* >/dev/null"
run "$clone/installer/install.sh" --uninstall "$p"
check "own userContent.css restored" has "$p/chrome/userContent.css" 'my content'
p=$work/s5/extra-file
mkdir -p "$p"
run "$clone/installer/install.sh" "$p"
echo 'x' > "$p/chrome/my-image.png"
run "$clone/installer/install.sh" --uninstall "$p"
check "other files in chrome/ are kept" test -f "$p/chrome/my-image.png"
p=$work/s5/own-core
mkdir -p "$p/chrome"
echo '/* mine */' > "$p/chrome/userChrome.css"
echo '/* my content */' > "$p/chrome/userContent.css"
run "$clone/installer/install.sh" --parts core "$p"
check "core over own chrome/: plan says it is moved" has "$work/out.txt" 'move your existing chrome/'
check "core over own chrome/: plan doesn't call userContent.css generated" lacks "$work/out.txt" 'remove the generated'
check "core over own chrome/: userContent.css kept in the backup" sh -c "grep -q 'my content' '$p'/chrome.backup-*/userContent.css"
p=$work/s5/nothing
mkdir -p "$p"
if run "$clone/installer/install.sh" --uninstall "$p"; then ok "uninstall with nothing installed exits 0"; else not_ok "uninstall with nothing installed exits 0" "$work/out.txt"; fi
check "it says nothing was installed" has "$work/out.txt" 'nothing installed'

echo "== stylesheets pref detection"
new_home s6
for c in commented true-then-false prefs-true none no-newline; do mkdir -p "$work/s6/$c"; done
echo "// $pref_line" > "$work/s6/commented/user.js"
printf '%s\n%s\n' "$pref_line" 'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", false);' > "$work/s6/true-then-false/user.js"
echo "$pref_line" > "$work/s6/prefs-true/prefs.js"
printf 'user_pref("a", 1);' > "$work/s6/no-newline/user.js"
for c in commented true-then-false none no-newline; do
  run "$clone/installer/install.sh" --parts core "$work/s6/$c"
  check "$c: line added" has "$work/out.txt" 'enabled toolkit'
  check "$c: last line enables it" test "$(tail -n 1 "$work/s6/$c/user.js")" = "$pref_line"
done
run "$clone/installer/install.sh" --parts core "$work/s6/prefs-true"
check "prefs-true: left alone" test ! -e "$work/s6/prefs-true/user.js"
check "no-newline: earlier line intact" has "$work/s6/no-newline/user.js" '^user_pref("a", 1);$'

echo "== browser.nova.enabled = false is pointed out"
new_home s11
nova_false='user_pref("browser.nova.enabled", false);'
for c in prefs user both on none; do mkdir -p "$work/s11/$c"; done
echo "$nova_false" > "$work/s11/prefs/prefs.js"
echo "$nova_false" > "$work/s11/user/user.js"
echo "$nova_false" > "$work/s11/both/prefs.js"
echo 'user_pref("browser.nova.enabled", true);' > "$work/s11/both/user.js"
printf '%s\n%s\n' "$nova_false" 'user_pref("browser.nova.enabled", true);' > "$work/s11/on/prefs.js"
run "$clone/installer/install.sh" "$work/s11/prefs"
check "prefs.js false: asks to reset it in about:config" has "$work/out.txt" 'about:config browser.nova.enabled is false'
check "prefs.js false: left unchanged" has "$work/s11/prefs/prefs.js" 'nova.enabled", false'
run "$clone/installer/install.sh" "$work/s11/user"
check "user.js false: asks to remove the user.js line" has "$work/out.txt" 'user.js sets browser.nova.enabled to false'
check "user.js false: line left alone" has "$work/s11/user/user.js" 'nova.enabled", false'
for c in both on none; do
  run "$clone/installer/install.sh" "$work/s11/$c"
  check "$c: no nova note" lacks "$work/out.txt" 'browser.nova.enabled'
done
run "$clone/installer/install.sh" --uninstall "$work/s11/prefs"
check "uninstall: no nova note" lacks "$work/out.txt" 'browser.nova.enabled'

echo "== old layout: the whole chrome/ linked to the repo"
if [ -n "$windows" ]; then
  skip "old layout (needs real symlinks)"
else
  new_home s7
  p=$work/s7/old
  mkdir -p "$p"
  ln -s "$clone/chrome" "$p/chrome"
  run "$clone/installer/install.sh" "$p"
  check "install replaces the old link" has "$work/out.txt" 'removed old whole-directory link'
  check "chrome/ is now a real directory" test ! -L "$p/chrome"
  rm -rf "$p/chrome"
  ln -s "$clone/chrome" "$p/chrome"
  run "$clone/installer/install.sh" --uninstall "$p"
  check "uninstall removes the old link" test ! -e "$p/chrome"
fi

echo "== Microsoft Store Firefox"
# The Store app keeps profiles.ini under %LOCALAPPDATA%\Packages\Mozilla.Firefox_*.
# install.sh reads APPDATA/LOCALAPPDATA on every OS, so this runs everywhere.
new_home s8
rm -rf "$HOME/.mozilla"
store=$LOCALAPPDATA/Packages/Mozilla.Firefox_n80bbvh6b1yt2/LocalCache/Roaming/Mozilla/Firefox
mkdir -p "$store/Profiles/x.default-release" "$store/Profiles/y"
printf '[Install1234]\nDefault=Profiles/x.default-release\n\n[Profile0]\nPath=Profiles/x.default-release\n\n[Profile1]\nPath=Profiles/y\n' \
  > "$store/profiles.ini"
run "$clone/installer/install.sh" --parts core
check "Store only: default profile found" test -f "$store/Profiles/x.default-release/chrome/userChrome.css"
check "Store only: other profile untouched" test ! -e "$store/Profiles/y/chrome"
run "$clone/installer/install.sh" --parts core --all-profiles
check "Store: --all-profiles covers its profiles" test -f "$store/Profiles/y/chrome/userChrome.css"
check "--all-profiles: no single-profile hint" lacks "$work/out.txt" 'Root Directory of the profile in use'
mkdir -p "$APPDATA/Mozilla/Firefox/Profiles/n"
printf '[Profile0]\nPath=Profiles/n\nDefault=1\n' > "$APPDATA/Mozilla/Firefox/profiles.ini"
run "$clone/installer/install.sh" --parts core
check "Store and normal install: the normal one wins" test -f "$APPDATA/Mozilla/Firefox/Profiles/n/chrome/userChrome.css"

echo "== the plan and the question"
new_home s9
p=$work/s9/own
mkdir -p "$p/chrome"
echo '/* mine */' > "$p/chrome/userChrome.css"
if has_setsid; then
  run_no_tty "$clone/installer/install.sh" "$p"
  code=$?
  if [ "$code" -eq 3 ]; then ok "no terminal, no --yes: exit code 3 (declined)"; else not_ok "no terminal, no --yes: exit code 3 (declined), got $code" "$work/out.txt"; fi
  check "no terminal: says to use --yes" has "$work/out.txt" 'Re-run with --yes'
  check "no terminal: the plan is still shown" has "$work/out.txt" "== $p"
  check "no terminal: chrome/ untouched" has "$p/chrome/userChrome.css" '/\* mine \*/'
  check "no terminal: no backup made" sh -c "! ls -d '$p'/chrome.backup-* 2>/dev/null"
  check "no terminal: no user.js written" test ! -e "$p/user.js"
  if run_no_tty "$repo/installer/get.sh" "$p"; then not_ok "get.sh without --yes and terminal: fails" "$work/out.txt"; else ok "get.sh without --yes and terminal: fails"; fi
  check "get.sh without --yes, first download: download removed" test ! -e "$dest"
  check "get.sh without --yes: profile untouched" test ! -e "$p/user.js"
  if run_no_tty "$clone/installer/uninstall.sh" "$p"; then not_ok "uninstall.sh without --yes and terminal: fails" "$work/out.txt"; else ok "uninstall.sh without --yes and terminal: fails"; fi
else
  skip "no-terminal checks (no setsid)"
fi
"$BASH" "$clone/installer/install.sh" -y "$p" > "$work/out.txt" 2>&1
check "-y works like --yes" test -f "$p/chrome/userChrome.css"
rm -rf "$p/chrome" "$p/user.js"
mv "$p"/chrome.backup-* "$p/chrome"
run "$clone/installer/install.sh" "$p"
check "plan: lists the profile" has "$work/out.txt" "== $p"
check "plan: mentions the chrome/ backup" has "$work/out.txt" 'move your existing chrome/'
check "plan: shows the link" has "$work/out.txt" "link chrome/classic -> $clone/chrome/classic"
check "plan: shows the user.js line" has "$work/out.txt" "add $pref_line to user.js"
check "plan: names the about:config pref" has "$work/out.txt" 'about:config toolkit.legacyUserProfileCustomizations.stylesheets = true'
check "plan: says how to check the profile" has "$work/out.txt" 'Root Directory of the profile in use'
run "$clone/installer/install.sh" "$p"
check "plan, second run: pref already on" has "$work/out.txt" 'already true: left as is'
check "plan, second run: no backup this time" lacks "$work/out.txt" 'move your existing chrome/'
run "$clone/installer/install.sh" --uninstall "$p"
check "uninstall plan: restores the backup" has "$work/out.txt" 'restore your earlier chrome/ from chrome.backup-'
check "uninstall plan: leaves the pref alone" has "$work/out.txt" 'is left as it is in user.js'
run "$clone/installer/install.sh" --uninstall "$work/s9"
check "uninstall plan: nothing to do" has "$work/out.txt" 'nothing to do'
if has_pty; then
  q=$work/s9/asked
  mkdir -p "$q"
  if run_answer n "$clone/installer/install.sh" "$q"; then not_ok "answer n: fails" "$work/out.txt"; else ok "answer n: fails"; fi
  check "answer n: says aborted" has "$work/out.txt" 'aborted; nothing changed'
  check "the question says what y does" has "$work/out.txt" 'Install the Classic Firefox styles by applying the changes listed above? \[y/N\]'
  check "no earlier download: no d to choose" lacks "$work/out.txt" '\[y/d/N\]'
  check "answer n: profile untouched" test -z "$(ls -A "$q")"
  run_answer y "$clone/installer/install.sh" "$q"
  check "answer y: installed" has "$q/chrome/userChrome.css" 'GENERATED by install.sh'
  run_answers '' "$clone/installer/install.sh" --uninstall "$q"
  check "empty answer: not uninstalled" test -f "$q/chrome/userChrome.css"
  check "uninstall question says what y does" has "$work/out.txt" 'Uninstall the Classic Firefox styles by applying'
  run_answers yes "$clone/installer/uninstall.sh" "$q"
  check "answer yes: uninstalled" test ! -e "$q/chrome"
  printf '\nn\n' | script -qec "$(printf '%q ' "$BASH" "$clone/installer/install.sh" "$q") > $(printf '%q' "$work/log.txt")" /dev/null > "$work/out.txt" 2>&1
  check "stdout redirected: plan also shown on the terminal" has "$work/out.txt" "== $q"
  check "stdout redirected: plan in the log too" has "$work/log.txt" "== $q"
  run_answers "y|n" "$clone/installer/install.sh" "$q"
  check "view: install.sh shown before the plan" has "$work/out.txt" 'Like yay: offer to read install.sh'
  check "view: says how to leave the viewer" has "$work/out.txt" 'quit that to continue'
  check "view, then n: nothing changed" test ! -e "$q/chrome"
  TEST_PAGER=no-such-pager run_answers "y|n" "$clone/installer/install.sh" "$q"
  check "missing PAGER: falls back and reaches the question" has "$work/out.txt" 'aborted; nothing changed'
  TEST_PAGER=false run_answers "y|n" "$clone/installer/install.sh" "$q"
  check "PAGER exits non-zero: no cat fallback" lacks "$work/out.txt" 'Like yay: offer to read'
  check "PAGER exits non-zero: reaches the question" has "$work/out.txt" 'aborted; nothing changed'
  new_home s10
  run "$repo/installer/get.sh"
  check "first download: no .previous" test ! -e "$dest/.previous"
  export CLASSIC_FIREFOX_ARCHIVE=$work/v2.tar.gz
  run_answers "d|y" "$repo/installer/get.sh"
  check "update: offers the changes" has "$work/out.txt" '\[y/d/N\]'
  check "update: d shows the changed line" has "$work/out.txt" '^+/\* changed in v2 \*/'
  check "update: unchanged files not in the diff" lacks "$work/out.txt" 'install.sh	'
  check "update: installed after y" has "$dest/chrome/classic/core.css" 'changed in v2'
  run "$repo/installer/get.sh"
  check "next update: .previous not nested" test ! -e "$dest/.previous/.previous"
  run_answers "|n" "$dest/installer/install.sh"
  check "same version again: no d" lacks "$work/out.txt" '\[y/d/N\]'
  run_answers n "$dest/installer/uninstall.sh"
  check "uninstall: no view question" lacks "$work/out.txt" 'View install'
  check "uninstall: the one answer goes to the real question" has "$work/out.txt" 'aborted; nothing changed'
  export CLASSIC_FIREFOX_ARCHIVE=$work/full.tar.gz

  echo "== Ctrl+C at a question after a get.sh update keeps the earlier version"
  new_home s17
  run "$repo/installer/get.sh"
  export CLASSIC_FIREFOX_ARCHIVE=$work/v2.tar.gz
  for at in install view; do
    if [ "$at" = install ]; then
      keys="wait_for 'View install'; printf '\n'; wait_for 'by applying the changes'; printf '\003'; wait_for 'kept the earlier'"
    else
      keys="wait_for 'View install'; printf '\003'; wait_for 'kept the earlier'"
    fi
    if run_keys "$keys" "$repo/installer/get.sh"; then not_ok "Ctrl+C at the $at question: exits non-zero" "$work/out.txt"; else ok "Ctrl+C at the $at question: exits non-zero"; fi
    check "Ctrl+C at the $at question: says so" has "$work/out.txt" 'kept the earlier download'
    check "Ctrl+C at the $at question: earlier version back" lacks "$dest/chrome/classic/core.css" 'changed in v2'
    check "Ctrl+C at the $at question: profile untouched" test -f "$ff/a/chrome/classic/core.css"
  done
  new_home s18
  run_keys "wait_for 'View install'; printf '\003'; wait_for 'removed the new download'" "$repo/installer/get.sh"
  check "Ctrl+C on a first download: download removed" test ! -e "$dest"
  export CLASSIC_FIREFOX_ARCHIVE=$work/full.tar.gz

  if command -v less >/dev/null; then
    # In less, Ctrl+C only stops a search: the installer must carry on after q. The key
    # goes once less shows the file (its line 2), not while it is starting.
    q=$work/s18/pager-ctrl-c
    mkdir -p "$q"
    TEST_PAGER='' run_keys "wait_for 'View install'; printf 'y\n'; wait_for 'Install this repo'; printf '\003'; sleep 0.5; printf 'q'; wait_for 'by applying the changes'; printf 'n\n'; wait_for 'aborted'" "$clone/installer/install.sh" "$q"
    check "Ctrl+C in less, then q: the plan follows" has "$work/out.txt" 'Classic Firefox will install (parts: all)'
    check "Ctrl+C in less, then q: the question follows" has "$work/out.txt" 'aborted; nothing changed'
  else
    skip "Ctrl+C in less (less not installed)"
  fi

  echo "== answering no after a get.sh update keeps the earlier version"
  new_home s13
  run "$repo/installer/get.sh"
  export CLASSIC_FIREFOX_ARCHIVE=$work/v2.tar.gz
  for answers in "|n" "d|n"; do
    if run_answers "$answers" "$repo/installer/get.sh"; then not_ok "update, $answers: exits non-zero" "$work/out.txt"; else ok "update, $answers: exits non-zero"; fi
    check "update, $answers: earlier version back" lacks "$dest/chrome/classic/core.css" 'changed in v2'
    check "update, $answers: says so" has "$work/out.txt" 'kept the earlier download'
    check "update, $answers: no .previous left" test ! -e "$dest/.previous"
    check "update, $answers: no .declined left" test ! -e "$dest.declined"
    check "update, $answers: profile link still valid" test -f "$ff/a/chrome/classic/core.css"
  done
  run "$repo/installer/get.sh"
  run_answers "|n" "$dest/installer/install.sh"
  check "install.sh run directly, n: no rollback" has "$dest/chrome/classic/core.css" 'changed in v2'
  new_home s14
  run_answers "|n" "$repo/installer/get.sh"
  check "first download, n: download removed" test ! -e "$dest"
  export CLASSIC_FIREFOX_ARCHIVE=$work/full.tar.gz
else
  skip "answer checks (needs util-linux script for a pseudo terminal)"
fi

echo "== the linked files are never deleted"
check "clone's chrome/classic is complete" test "$(find "$clone/chrome/classic" -type f | wc -l)" = "$classic_files"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
