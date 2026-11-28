#!/usr/bin/env bash
# Snapshot every browser.nova.enabled-gated CSS block in every file that has one (Nova and classic branches)
# from the installed Firefox into reference/<version>/.
set -euo pipefail
FF=${FF:-/usr/lib/firefox}
here=$(cd "$(dirname "$0")/.." && pwd)
ver=$("$FF/firefox" --version 2>/dev/null | awk '{print $3}' | cut -d. -f1)
out="$here/reference/${ver:-unknown}"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
unzip -qo "$FF/browser/omni.ja" '*.css' -d "$tmp/browser" || true
unzip -qo "$FF/omni.ja" '*.css' -d "$tmp/toolkit" 2>/dev/null || true   # prepended header -> warnings
mkdir -p "$out"
# every CSS file that branches on the Nova pref, from both omni.ja trees
mapfile -t files < <(cd "$tmp" && grep -rl 'browser.nova.enabled' --include='*.css' browser toolkit | sort)
for f in "${files[@]}"; do
  [ -f "$tmp/$f" ] || { echo "missing: $f" >&2; continue; }
  name=$(echo "${f#*/chrome/}" | tr / _)
  python3 -I "$here/tools/nova_blocks.py" "$tmp/$f" "${f#*/}" > "$out/$name"
  cp "$tmp/$f" "$out/full_$name"
done
echo "wrote $out"
