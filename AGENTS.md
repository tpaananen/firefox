# AGENTS.md

This repo restores the classic, pre-Nova look of Firefox once Nova is forced on (December
2026). The main user runs vertical tabs in the narrow, collapsed strip at normal density,
with a third-party AMOLED (all black) lightweight theme.

It ships as two parts that install separately or together
(`./install.sh --parts core|extended|all`, default `all`):

- **core**: tabs (vertical and horizontal), the sidebar frame, toolbars, and the closed
  urlbar. This was the original scope.
- **extended**: popups and panels (urlbar dropdown, app menu, trust panel, downloads,
  container colours), findbar, infobars, sidebar panel pages, and in-content pages
  (about:preferences, about:firefoxview, about:privatebrowsing, … through
  `userContent.css`).

## Layout

```
chrome/userChrome.css          both parts, for a manual copy (install.sh writes its own)
chrome/userContent.css         extended part's content side, for a manual copy
chrome/classic/tokens.css      GENERATED (tools/build-tokens.sh), shared base of both parts
chrome/classic/tokens-extended.css  GENERATED, extended: urlbarview, panel-list/-item, moz-* tokens
chrome/classic/tokens-content.css   GENERATED, both of the above wrapped to about:/chrome: documents
chrome/classic/core.css        core part: @import list of the four files below
chrome/classic/vertical-tabs.css  hand-written; the priority (also tab visuals shared with horizontal)
chrome/classic/horizontal-tabs.css  hand-written; horizontal-only rules, incl. classic sizing
chrome/classic/sidebar.css     hand-written
chrome/classic/toolbars.css    hand-written
chrome/classic/extended.css    extended part, chrome side: @import list of the three below
chrome/classic/panels.css      hand-written; containers, trust panel, app menu, downloads
chrome/classic/content-bars.css  hand-written; findbar, infobars
chrome/classic/chrome-extras.css  hand-written; sidebar border, fire button, private bg, sidebar pages
chrome/classic/extended-content.css  extended part, content side: @import list
chrome/classic/content-pages.css  hand-written; about: pages, every rule inside @-moz-document
reference/161/                 snapshot of Firefox 161 CSS (see below)
tools/extract-reference.sh     snapshot every Nova-gated file of the installed Firefox
tools/nova_blocks.py           dump every browser.nova.enabled-gated block, with its context
tools/token_cascade.py         classic cascade of every Nova-touched design token, per document type
tools/token_diff.py            same-file classic value per Nova token (component token files)
tools/build-tokens.sh          reference/161 -> the three generated token files
install.sh                     install a part set into a profile (see below)
install.ps1                    Windows port of install.sh (PowerShell, no Git Bash)
get.sh, get.ps1                one-line web installers: download main, then run the installer
uninstall.sh, uninstall.ps1    offline uninstallers: run the installer with --uninstall / -Uninstall
tests/test-install.sh          installer tests (bash 3.2+, Linux/macOS/Git Bash), fake archive + HOME
tests/test-install.ps1         installer tests (PowerShell 5.1 and pwsh, all OSes), fake zip + APPDATA
.github/workflows/test.yml     runs both on Linux, macOS (/bin/bash 3.2) and Windows (5.1 and pwsh)
```

`install.sh [--parts core|extended|all] [--all-profiles | profile]` makes the profile's `chrome/` a real
directory. It symlinks `chrome/classic` to the repo, so edits are live (the user only has to
restart Firefox), and generates `userChrome.css` (and, unless the part set is core,
`userContent.css`) as import lists for the chosen parts. Re-run it to switch parts. It
replaces the old whole-`chrome/` symlink and backs up any other `chrome/` that it didn't
generate. It finds the default profile on Linux, macOS (`~/Library/Application Support/Firefox`,
which needs Full Disk Access for the terminal app. install.sh says so when it can't read it)
and Windows under Git Bash (`%APPDATA%\Mozilla\Firefox`, CRLF `profiles.ini`; Microsoft Store Firefox
under `%LOCALAPPDATA%\Packages\Mozilla.Firefox_*\LocalCache\Roaming\Mozilla\Firefox`, searched last, so
a normal install wins; install.ps1 does the same). On Windows it
tries a native symlink, then a directory junction, and copies only as a last resort. A copy
isn't live, so re-run after every edit. WSL isn't supported. When `profiles.ini` has several
`[Install…]` sections (for example release plus ESR), it picks the profile whose `prefs.js` is
newest and prints the others. `--all-profiles` (opt-in) instead installs into every
`[Profile…]` of every `profiles.ini` found. It must stay bash 3.2 compatible (macOS), so
no `mapfile` or other bash 4 features. If the profile doesn't already have
`toolkit.legacyUserProfileCustomizations.stylesheets` true in `prefs.js` or `user.js`, it
appends it to `user.js`.

`install.ps1` is the same installer for Windows without Git Bash (`-Parts`, `-AllProfiles`,
`-ProfilePath`, plus `-Source`). Keep it in step with install.sh: same profile choice, backups,
user.js line and the exact `GENERATED by install.sh` header, so each recognises the other's
output. It must stay Windows PowerShell 5.1 compatible, never `exit` (get.ps1 runs it as a
scriptblock, so exit would close the user's window), and never `Remove-Item -Recurse` a
junction (5.1 deletes the target's files): remove links only through `Remove-LinkOrDir`,
which decides by the reparse attribute and uses `[IO.Directory]::Delete`. Resolve paths the
user typed (`-Source`, `-ProfilePath`) with `Resolve-UserPath`
(`GetUnresolvedProviderPathFromPSPath`), because `[IO.Path]::GetFullPath` ignores `cd`.
Both installers treat the stylesheets pref as on only when the last uncommented user.js
line for it says true, or, with no such line, prefs.js does; otherwise they append it.

For people without git, `get.sh` (`curl … | bash`) and `get.ps1` (`irm … | iex`) download
the main-branch archive (only install.sh/install.ps1, uninstall.sh/uninstall.ps1 if present,
and `chrome/`; get.ps1 reads the zip entry by entry because `reference/` paths pass 260
characters), swap it into
`~/.local/share/classic-firefox` or `%LOCALAPPDATA%\classic-firefox` (a fixed path, so the
profile's link survives updates) and run the installer from there, passing all options on.
`CLASSIC_FIREFOX_ARCHIVE` points them at another URL or a local archive for testing.

`--uninstall` (`-Uninstall`; `uninstall.sh`/`uninstall.ps1` are wrappers that ship in the
download folder, so uninstalling needs no network) undoes one install in the same profile
selection: it removes the `classic` link (the link only, never through it), the generated
`userChrome.css`/`userContent.css` and an empty `chrome/`, then restores the newest
`userContent.css.backup-*` and, if `chrome/` is gone, the newest `chrome.backup-*`. Run from
get's download folder, it deletes that folder unless a profile in profiles.ini still links
into it. It leaves the stylesheets pref alone.

Keep the parts independent. Core files must not depend on extended ones, and new non-tab
work goes into the extended files, so `--parts core` keeps looking exactly as it did.

## How Nova is gated, and why the snapshot matters

Firefox 161 switches between the two designs with
`@media -moz-pref("browser.nova.enabled")` and `@media not -moz-pref(...)`. Design tokens
also sit in `@layer tokens-*-nova` layers inside that gate. The pref
(defaults/preferences/firefox.js) is due to be removed. The classic branches will most
likely be deleted with it, so `reference/161/` is the only record of the classic values.
Never delete it.

The snapshot covers every CSS file in both omni.ja trees that mentions the pref (100 files
in 161), including ones not styled yet, because they can't be recovered later.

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
styling. `token_diff.py` has a `SIZING` set of tokens that both generators deliberately
skip. Keep that list up to date when you add tokens.

**Exception: horizontal tabs.** The horizontal strip is 44px in both designs (Nova: 32px
tab plus 2×6px margin, classic: 36px plus 2×4px), so `horizontal-tabs.css` restores classic
tab sizing under `@media not -moz-pref("sidebar.verticalTabs")`. It's hand-set there, and
the tokens stay in `SIZING` so tokens.css never applies them globally.

**Extended part.** Outside the tab strip there is no 50px constraint, but the rule is the
same for consistency: radii, borders, shadows and colours, not spacing.
`token_diff.py --no-spacing` (used for tokens-extended.css) also skips every token whose
name matches `SPACING_RE`. The one exception is padding that is part of a restored box: a
classic bordered card without its padding looks broken (the trust panel inner boxes, the
sidebar `moz-card`).

Example of working within Nova's geometry: Nova gives every `.tab-background` a 1px
transparent border. It is kept, because removing it changes the tab size. As a result, the
classic container stripe gets negative 1px margins so it sits on that border and isn't
hidden under the audio/mute overlay.

## How tokens are generated

Chrome windows load `tokens-shared` + `tokens-platform` (global-shared.css), and
in-content pages load `tokens-shared` + `tokens-brand` (in-content/common-shared.css).
A token's classic value often comes from a different file than Nova's override. For
example, Nova sets `--text-color` in tokens-shared's foundation-nova layer, and classic takes
it from platform or brand. So `token_cascade.py` re-emits, for each token any Nova gate
touches, every classic declaration from the files that document type loads, in author
cascade order (layer, file, source). The classic forced-colors/prefers-contrast branches
come along too. Selectors are `:where()`-wrapped, so within the user sheet source order
decides and any hand-written override with real specificity wins. tokens.css is the
chrome set (plus tab and urlbar tokens). tokens-content.css is the content set.

Component token files (panel-list, moz-toggle, urlbarview, …) are self-contained, so
`token_diff.py` (same file, same context) still handles them, into tokens-extended.css.

## Override mechanics

- userChrome.css is a user-level sheet. **User `!important` beats author CSS, including
  inline styles and `@layer` tokens.** Every override needs `!important`. Nesting is
  fine (Firefox supports CSS nesting).
- Shadow DOM: shadow `:host` rules re-declare tokens on the host, so set tokens on the
  host element itself (for example `.urlbar` for urlbar variables). A user `!important` on
  the host beats `:host`. **User-sheet rules also match elements inside shadow trees**
  (verified headless on 161), so a bare selector like `.icon-container` or `moz-card`
  reaches into components. A `:root`-prefixed selector can't, because it stops at the
  shadow boundary. That's why token_diff emits a bare host selector next to `:root`
  (`file.css=HOST` arguments in build-tokens.sh). The sidebar launcher (sidebar-main.css)
  only had Nova *sizing* changes, so nothing there needed overriding.
- **userContent.css also applies to every website.** Every content-side rule must sit
  inside `@-moz-document url-prefix("about:"…)`. tokens-content.css is the token set
  wrapped that way. A site's own `--text-color` and similar must never change. The headless
  check uses a file:// page that sets those variables.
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

- Installer changes (install.sh/.ps1, get.sh/.ps1, uninstall.*): run `bash tests/test-install.sh`
  and `pwsh tests/test-install.ps1` (pwsh is in the AUR as `powershell-bin`). Both build a fake
  GitHub archive from the working tree and use a throwaway HOME/APPDATA, so real profiles are
  never touched. Add a scenario for every bug fixed. CI runs them on all three OSes; only CI
  covers Windows junctions and Windows PowerShell 5.1. pwsh on Linux gets symlinks instead of
  junctions (install.ps1 checks the link really exists, because pwsh there silently creates
  no junction).
- Parse check, which finds declarations Firefox silently drops: inline each sheet into
  an HTML page whose script walks `sheet.cssRules` and lists every source `!important`
  property that never shows up. Then run
  `firefox --headless --no-remote --profile <scratch profile> --screenshot out.png file://…`
  and read the PNG.
- In-content pages *can* be checked headless. Install a part set into a scratch profile
  (`./install.sh --parts all <dir>`, plus a `user.js` that enables
  `toolkit.legacyUserProfileCustomizations.stylesheets`) and screenshot `about:preferences`
  etc. Compare against a profile with `browser.nova.enabled=false`.
- Headless screenshots only capture page content, not the browser's own toolbars and
  tabs. Visual checks need the user's real browser. They send screenshots: compare against
  Nova (`browser.nova.enabled=true`, the default and the December target) and against
  `false` (161's own classic).
- Check list: collapsed strip (favicon centred, mute overlay, pinned tab, container tab,
  tab groups collapsed and expanded), expanded or expand-on-hover sidebar, the selected
  tab, the sidebar panel, the urlbar, light/dark/lwtheme. Horizontal tabs
  (`sidebar.verticalTabs=false`): strip height, close-button shrink on hover, audio
  button, group label chip and line end, split view, compact density. Extended: urlbar
  dropdown, app menu, trust panel, downloads panel, container menu and urlbar label,
  findbar, an infobar, the sidebar bookmarks/history panel, about:preferences,
  about:privatebrowsing (both in and outside a private window).

## Known gaps

- The urlbar's *open* dropdown keeps Nova's joint-background geometry. Classic's
  "grow over the toolbar" values were removed along with it.
- The content-area frame keeps Nova's border and shape, with the classic 8px radius.
- Structural Nova redesigns keep Nova's layout, with classic colours and shapes: the trust
  panel card and shield graphic, the app-menu update banner (pulse ring), the Nova FxA
  label, the downloads blocked subview, the about:addons card messages, the
  about:privatebrowsing page, about:welcome, and the new tab page (a separate Nova
  stylesheet, so tokens only).
- The extension popup body keeps Nova's 24px radius (extension-popup-panel.css:8). It
  can't be scoped to popups only from userContent.css.
- The selected open-tab row in the sidebar keeps Nova's look (it's tab styling).
- The colour palette (`--color-*`) is restored globally. Nova-only shades
  (gray-05/15/…, violet-desaturated-*) remain, so a Nova rule that uses them may look
  slightly off.

## After a Firefox update

Run `tools/extract-reference.sh` to snapshot the new version, then diff its `full_*` files
against `reference/161/` to find renamed tokens or selectors. Keep generating tokens.css
from 161, because newer snapshots will not contain classic values.

## Commit messages

Never commit (or push). The user commits themselves and asks for a message based on the
current changes. When asked for a commit message, keep it compact: a short subject line and a few
brief lines or bullets on what changed and why, not a full write-up. Never add
`Co-Authored-By` or other attribution lines.

Start the subject line with a type prefix: `feat:` (new behaviour), `fix:` (bug fix),
`docs:` (documentation only) or `chore:` (tooling, tests, CI, housekeeping). For a mixed
commit, use the prefix of the main change.
