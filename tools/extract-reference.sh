#!/usr/bin/env bash
# Snapshot every browser.nova.enabled-gated CSS block (Nova and classic branches)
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
files=(
  browser/chrome/browser/skin/classic/browser/tabbrowser/tabs.css
  browser/chrome/browser/skin/classic/browser/tabbrowser/tab.tokens.css
  browser/chrome/browser/skin/classic/browser/tabbrowser/tabs-navbar.tokens.css
  browser/chrome/browser/skin/classic/browser/tabbrowser/content-area.css
  browser/chrome/browser/skin/classic/browser/sidebar.css
  browser/chrome/browser/skin/classic/browser/browser-shared.css
  browser/chrome/browser/skin/classic/browser/browser-colors.css
  browser/chrome/browser/skin/classic/browser/toolbarbutton-icons.css
  browser/chrome/browser/skin/classic/browser/urlbar.css
  browser/chrome/browser/skin/classic/browser/urlbar/urlbar.tokens.css
  browser/chrome/browser/skin/classic/browser/urlbar/variables.css
  browser/chrome/browser/content/browser/sidebar/sidebar-main.css
  toolkit/chrome/toolkit/skin/classic/global/design-system/tokens-shared.css
  toolkit/chrome/toolkit/skin/classic/global/design-system/tokens-platform.css
  toolkit/chrome/toolkit/skin/classic/global/design-system/tokens-brand.css
  toolkit/chrome/toolkit/skin/classic/global/design-system/toolbar.css
)
for f in "${files[@]}"; do
  [ -f "$tmp/$f" ] || { echo "missing: $f" >&2; continue; }
  name=$(echo "${f#*/chrome/}" | tr / _)
  python3 -I "$here/tools/nova_blocks.py" "$tmp/$f" "${f#*/}" > "$out/$name"
  cp "$tmp/$f" "$out/full_$name"
done
echo "wrote $out"
