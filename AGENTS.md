# AGENTS.md

This repo has a `userChrome.css`. It restores the classic, pre-Nova look of Firefox's
always-visible chrome once Nova is forced on (December 2026). The main user runs vertical
tabs in the narrow, collapsed strip at normal density, with a third-party AMOLED (all black)
lightweight theme. Settings and other in-content pages are out of scope.

## Layout

```
chrome/userChrome.css          @import list only
chrome/classic/tokens.css      GENERATED: do not hand-edit, run tools/build-tokens.sh
chrome/classic/vertical-tabs.css  hand-written; the priority (also tab visuals shared with horizontal)
chrome/classic/horizontal-tabs.css  hand-written; horizontal-only rules, incl. classic sizing
chrome/classic/sidebar.css     hand-written
chrome/classic/toolbars.css    hand-written
reference/161/                 snapshot of Firefox 161 CSS (see below)
tools/extract-reference.sh     snapshot the installed Firefox into reference/<version>/
tools/nova_blocks.py           dump every browser.nova.enabled-gated block, with its context
tools/token_diff.py            classic value for every token a *-nova layer redefines
tools/build-tokens.sh          reference/161 -> chrome/classic/tokens.css
install.sh                     symlink chrome/ into the default profile (backs up the old one)
```

`install.sh` symlinks `chrome/`, so edits to the repo are live in the profile. The user
only has to restart Firefox.

## How Nova is gated, and why the snapshot matters

Firefox 161 switches between the two designs with
`@media -moz-pref("browser.nova.enabled")` and `@media not -moz-pref(...)`. Design tokens
also sit in `@layer tokens-*-nova` layers inside that gate. The pref
(defaults/preferences/firefox.js) is due to be removed. The classic branches will most
likely be deleted with it, so `reference/161/` is the only record of the classic values.
Never delete it.

- `reference/161/<file>.css`: only the gated blocks, each with a header saying CLASSIC or
  NOVA, its source line and its enclosing selector chain.
- `reference/161/full_<file>.css`: the complete source file. Line numbers cited in
  the comments in `chrome/classic/*.css` refer to these files.

The installed Firefox lives at `/usr/lib/firefox`. Its `browser/omni.ja` and `omni.ja`
are zip files with a prepended header. `unzip` prints warnings but extracts them fine.

## Core decision: Nova layout, classic look

Setting `browser.nova.enabled=false` on 161 looks broken in the collapsed vertical strip:
favicons are clipped and the mute icon overlaps them. Nova pins the strip at 50px
(`--tab-margin-inline-inner: 9px` plus a 32px tab background, 20px content buttons,
`--sidebar-launcher-button-padding-inline` tied to the tab margin). The classic sizes
(36px min-height, 24px buttons, 8px margins) no longer fit it.

So **do not restore classic sizing or spacing tokens.** Restore only visuals: radii,
colours, borders, shadows, the selected-tab treatment, the container stripe and tab-group
styling. `token_diff.py` has a `SIZING` set of tokens it deliberately skips. Keep that list
up to date when you add tokens.

**Exception: horizontal tabs.** The horizontal strip is 44px in both designs (Nova: 32px
tab plus 2×6px margin, classic: 36px plus 2×4px), so `horizontal-tabs.css` restores classic
tab sizing under `@media not -moz-pref("sidebar.verticalTabs")`. It's hand-set there, and
the tokens stay in `SIZING` so tokens.css never applies them globally.

Example of working within Nova's geometry: Nova gives every `.tab-background` a 1px
transparent border. It is kept, because removing it changes the tab size. As a result, the
classic container stripe gets negative 1px margins so it sits on that border and isn't
hidden under the audio/mute overlay.

## Override mechanics

- userChrome.css is a user-level sheet. **User `!important` beats author CSS, including
  inline styles and `@layer` tokens.** Every override needs `!important`. Nesting is
  fine (Firefox supports CSS nesting).
- Shadow DOM: only inherited custom properties cross into it. Shadow `:host` rules
  re-declare tokens on the host, so target the host element directly when needed. An
  example is `.urlbar` for urlbar variables. The sidebar launcher (sidebar-main.css) only
  had Nova *sizing* changes, so nothing there needed overriding.
- `-moz-pref()` media queries work in userChrome.css, so the sheet can branch on
  `sidebar.revamp`, `sidebar.visibility` and similar prefs.

## Theme safety: don't block lightweight themes

The user's AMOLED theme sets only toolbar, frame, field, popup, tab-line and loading
colours. Everything else falls back to tokens. A blanket `:root { --x: … !important }`
would beat the theme's inline values, so overrides are scoped like this:

1. **Theme-settable tokens** (`ThemeVariableMap.sys.mjs` / `LightweightThemeConsumer.sys.mjs`,
   listed in `THEMED` in token_diff.py) apply only when the theme hasn't set them inline:
   `:root:not([style*="--token:"])`. The colon avoids prefix collisions such as
   `--toolbar-field-background-color` vs `...-focus`.
2. **Tokens that browser CSS redefines under `:root[lwtheme]`** (`LWT_SCOPED`) are only
   overridden under `:root:is([theme-in-app], :not([lwtheme]))`.
3. Accessibility branches (`forced-colors`, `prefers-contrast`) are left as Firefox ships them.

## Verifying

- Parse check, which finds declarations Firefox silently drops: inline each sheet into
  an HTML page whose script walks `sheet.cssRules` and lists every source `!important`
  property that never shows up. Then run
  `firefox --headless --no-remote --profile <scratch profile> --screenshot out.png file://…`
  and read the PNG.
- Headless screenshots only capture page content, not the browser's own toolbars and
  tabs. Visual checks need the user's real browser. They send screenshots: compare against
  Nova (`browser.nova.enabled=true`, the default and the December target) and against
  `false` (161's own classic).
- Check list: collapsed strip (favicon centred, mute overlay, pinned tab, container tab,
  tab groups collapsed and expanded), expanded or expand-on-hover sidebar, the selected
  tab, the sidebar panel, the urlbar, light/dark/lwtheme. Horizontal tabs
  (`sidebar.verticalTabs=false`): strip height, close-button shrink on hover, audio
  button, group label chip and line end, split view, compact density.

## Known gaps

- The urlbar's *open* dropdown keeps Nova's joint-background geometry. Classic's
  "grow over the toolbar" values were removed along with it.
- The content-area frame keeps Nova's border and shape, with the classic 8px radius.
- The colour palette (`--color-*`) is restored globally. Nova-only shades
  (gray-05/15/…, violet-desaturated-*) remain, so a Nova rule that uses them may look
  slightly off.

## After a Firefox update

Run `tools/extract-reference.sh` to snapshot the new version, then diff its `full_*` files
against `reference/161/` to find renamed tokens or selectors. Keep generating tokens.css
from 161, because newer snapshots will not contain classic values.
