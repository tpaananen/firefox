#!/usr/bin/env bash
# Tests for tools/release.sh:  bash tools/tests/test-release.sh     (KEEP=1 keeps the temp dir)
# Every scenario runs in a throwaway repository with a bare "origin", and a stub build
# script (the real one has its own scenarios in installer/tests/test-install.sh). The real
# repository is never touched. bash 3.2 compatible.
set -u

repo=$(cd "$(dirname "$0")/../.." && pwd -P)
work=$(cd "$(mktemp -d)" && pwd -P)
if [ -n "${KEEP:-}" ]; then echo "keeping $work"; else trap 'rm -rf "$work"' EXIT; fi

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
not_ok() { fail=$((fail + 1)); echo "FAIL $1"; [ -z "${2:-}" ] || sed 's/^/     | /' "$2"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else not_ok "$d" "$work/out.txt"; fi; }
has() { grep -q -- "$2" "$1" 2>/dev/null; }

# CI runners have no git identity, and release.sh's annotated tag needs one.
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git_() { git "$@"; }
stub_ok=$work/build-ok.sh
printf '#!/bin/sh\nexit 0\n' > "$stub_ok"
stub_bad=$work/build-bad.sh
printf '#!/bin/sh\necho "stub build fails" >&2\nexit 1\n' > "$stub_bad"
chmod +x "$stub_ok" "$stub_bad"

# new_repo NAME: $origin (bare) and $clone on main with one commit pushed; release.sh
# copied into the clone (it works relative to its own folder).
new_repo() {
  origin=$work/$1-origin.git clone=$work/$1
  git init -q --bare -b main "$origin"
  git clone -q "$origin" "$clone" 2>/dev/null
  mkdir -p "$clone/tools"
  cp "$repo/tools/release.sh" "$clone/tools/release.sh"
  (cd "$clone" && git checkout -q -b main 2>/dev/null; echo 1 > f; git add -A && git_ commit -qm "feat: first" && git push -q origin main)
}
# more: one more commit, pushed.
more() { (cd "$clone" && echo "$RANDOM" >> f && git add -A && git_ commit -qm "fix: more" && git push -q origin main); }
# rel ARGS...: runs release.sh in the clone; output in out.txt, status in $code.
rel() {
  (cd "$clone" && RELEASE_BUILD_SCRIPT=${BUILD:-$stub_ok} "$BASH" tools/release.sh --skip-tests "$@") > "$work/out.txt" 2>&1
  code=$?
}
tags() { git -C "$clone" tag --list | tr '\n' ' '; }
remote_tags() { git -C "$origin" tag --list | tr '\n' ' '; }
refused() { # DESCRIPTION CODE TEXT: the last rel was refused with CODE and TEXT, nothing tagged
  [ "$code" -eq "$2" ] && has "$work/out.txt" "$3"
}

echo "== first release and bumps"
new_repo r1
rel --dry-run
check "no tags: patch is v161.0.0" has "$work/out.txt" '> v161.0.0'
check "dry run: exits 0, nothing tagged" test "$code" -eq 0 -a -z "$(tags)"
rel --yes
check "real run: exits 0" test "$code" -eq 0
check "tag created locally" test "$(tags)" = "v161.0.0 "
check "tag pushed to origin" test "$(remote_tags)" = "v161.0.0 "
check "tag is annotated" test "$(git -C "$clone" cat-file -t v161.0.0)" = tag
rel --yes
check "no new commits: refused" refused x 1 'nothing to release'
more
for kind in "patch v161.0.1" "minor v161.1.0"; do
  set -- $kind
  rel "$1" --dry-run
  check "$1 from v161.0.0 is $2" has "$work/out.txt" "> $2"
done
rel --dry-run
check "default is patch" has "$work/out.txt" '> v161.0.1'
check "the change list shows the new commit" has "$work/out.txt" 'fix: more'
rel major --dry-run
check "the major keyword is refused: it is the Firefox major" refused x 2 'Firefox major'
rel v162.0.0 --dry-run
check "a new Firefox major v162.0.0 accepted" has "$work/out.txt" '> v162.0.0'
rel v162.1.0 --dry-run
check "a new major must start at N.0.0" refused x 1 'starts at v162.0.0'
rel v161.2.3 --dry-run
check "explicit version accepted" has "$work/out.txt" '> v161.2.3'
rel 161.2.3 --dry-run
check "explicit version without v accepted" has "$work/out.txt" '> v161.2.3'
rel v161.0.0 --dry-run
check "equal version refused" refused x 1 'not newer'
rel v160.9.0 --dry-run
check "lower version refused" refused x 1 'not newer'
rel v161.2 --dry-run
check "malformed version refused" refused x 1 'not a version'
rel banana --dry-run
check "unknown argument: usage, exit 2" refused x 2 'usage'
check "nothing tagged by the refusals" test "$(tags)" = "v161.0.0 "
rel v161.10.0 --dry-run
check "1.10.0 is newer than 1.0.0 (not compared as text)" has "$work/out.txt" '> v161.10.0'

echo "== the first release starts the scheme"
new_repo r1b
for v in v1.0.0 v160.0.0 v161.0.1 v170.4.2; do
  rel "$v" --dry-run
  check "first release $v refused" refused x 1 'the first release is v161.0.0'
done
rel v161.0.0 --dry-run
check "first release v161.0.0 accepted" has "$work/out.txt" '> v161.0.0'
rel v162.0.0 --dry-run
check "first release may be a later Firefox major" has "$work/out.txt" '> v162.0.0'
rel v161.0.0-preview.1 --dry-run
check "first preview of v161.0.0 accepted" has "$work/out.txt" '> v161.0.0-preview.1'

echo "== preflight refusals"
new_repo r2
echo dirty >> "$clone/f"
rel --dry-run
check "dirty tree refused" refused x 1 'not clean'
git -C "$clone" checkout -q -- f
git -C "$clone" checkout -q -b feature
rel --dry-run
check "wrong branch refused" refused x 1 'not on main'
git -C "$clone" checkout -q main
(cd "$clone" && echo x >> f && git add -A && git_ commit -qm unpushed)
rel --dry-run
check "unpushed commit refused" refused x 1 'differs from origin/main'
check "nothing tagged by the preflight refusals" test -z "$(tags)"

echo "== a failing build, a refusing remote, no terminal"
new_repo r3
BUILD=$stub_bad rel --yes
check "failing dry build: refused, nothing tagged" test "$code" -eq 1 -a -z "$(tags)" -a -z "$(remote_tags)"
# A hook that rejects tags only (the branch is already pushed).
printf '#!/bin/sh\nwhile read old new ref; do case $ref in refs/tags/*) exit 1 ;; esac; done\n' > "$origin/hooks/pre-receive"
chmod +x "$origin/hooks/pre-receive"
rel --yes
check "refused push: exits 1" test "$code" -eq 1
check "refused push: local tag removed again" test -z "$(tags)"
rm -f "$origin/hooks/pre-receive"
if command -v setsid >/dev/null; then
  (cd "$clone" && RELEASE_BUILD_SCRIPT=$stub_ok setsid -w "$BASH" tools/release.sh --skip-tests < /dev/null) > "$work/out.txt" 2>&1
  code=$?
  check "no terminal and no --yes: exit 3, nothing tagged" test "$code" -eq 3 -a -z "$(tags)"
else
  echo "skip no-terminal check (needs setsid)"
fi

echo "== previews"
new_repo r4
rel --yes
more
rel patch --preview --dry-run
check "first preview of the next patch" has "$work/out.txt" '> v161.0.1-preview.1'
check "preview is described as a pre-release" has "$work/out.txt" 'pre-release'
rel minor --preview --yes
check "minor preview tagged and pushed" test "$(remote_tags)" = "v161.0.0 v161.1.0-preview.1 "
rel minor --preview --yes
check "same commit again: refused" refused x 1 'already has a preview'
more
rel minor --preview --yes
check "second preview counts up" test "$(remote_tags)" = "v161.0.0 v161.1.0-preview.1 v161.1.0-preview.2 "
rel --dry-run
check "stable patch ignores previews as a base" has "$work/out.txt" '> v161.0.1'
rel minor --dry-run
check "stable release of previewed version needs no new commit" has "$work/out.txt" '> v161.1.0'
check "stable list is compared with the stable tag" has "$work/out.txt" 'v161.0.0 -> v161.1.0'
rel v161.2.0-rc.1 --yes
check "explicit rc tag is a preview and pushed" has "$work/out.txt" 'pre-release'
check "rc tag on origin" test "$(git -C "$origin" tag --list 'v161.2.0-rc.1')" = v161.2.0-rc.1
more
rel v161.1.0 --preview --dry-run
check "--preview with a stable version refused" refused x 1 'name it'
rel v161.0.0-rc.1 --dry-run
check "preview of an old version refused" refused x 1 'not newer'
rel minor --yes
check "stable minor after previews" test -n "$(git -C "$origin" tag --list v161.1.0)"
more
rel --yes
check "after the stable, the latest is the stable one" has "$work/out.txt" 'v161.1.0 -> v161.1.1'

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
