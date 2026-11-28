# AGENTS.md

Restores the classic (pre-Nova) Firefox look once Nova is forced on (December 2026). The
main user runs collapsed vertical tabs at normal density with a third-party AMOLED (all
black) lightweight theme.

Two parts, installable separately (`./installer/install.sh --parts core|extended|all`,
default `all`):

- **core**: tabs (vertical and horizontal), sidebar frame, toolbars, closed urlbar.
- **extended**: popups/panels (urlbar dropdown, app menu, trust panel, downloads, container
  colours), findbar, infobars, sidebar panel pages, and about: pages via `userContent.css`.

Core must never depend on extended. New non-tab work goes into extended, so `--parts core`
keeps looking exactly as it did.

## Layout

```text
chrome/userChrome.css, userContent.css  for a manual copy (install.sh writes its own)
chrome/classic/tokens.css            GENERATED, base of both parts
chrome/classic/tokens-extended.css   GENERATED, extended: urlbarview, panel-list/-item, moz-*
chrome/classic/tokens-content.css    GENERATED, both above wrapped to about:/chrome: documents
chrome/classic/core.css              core @import list:
  vertical-tabs.css                    the priority; also tab visuals shared with horizontal
  horizontal-tabs.css                  horizontal-only rules, incl. classic sizing
  sidebar.css, toolbars.css
chrome/classic/extended.css          extended chrome @import list:
  panels.css                           containers, trust panel, app menu, downloads
  content-bars.css                     findbar, infobars
  chrome-extras.css                    sidebar border, fire button, private bg, sidebar pages
chrome/classic/extended-content.css  extended content @import list:
  content-pages.css                    about: pages, every rule inside @-moz-document
reference/161/                       snapshot of Firefox 161 CSS. NEVER delete
tools/extract-reference.sh           snapshot every Nova-gated file of the installed Firefox
tools/nova_blocks.py                 dump every browser.nova.enabled-gated block, with context
tools/token_cascade.py               classic cascade of Nova-touched tokens, per document type
tools/token_diff.py                  same-file classic value per token (component token files)
tools/build-tokens.sh                reference/161 -> the three generated token files
installer/                           everything installer-related:
  install.sh, install.ps1              installer (bash; PowerShell without Git Bash)
  get.sh, get.ps1                      one-line web installers
  uninstall.sh, uninstall.ps1          offline uninstallers (--uninstall / -Uninstall)
  tests/test-install.sh, .ps1          installer tests; CI: .github/workflows/test.yml
get.sh, get.ps1                      stubs for the old one-line URLs: run installer/get.*
```

## Installers

The installers find `chrome/classic` in their folder's parent (`root` in install.sh,
`-Source` in install.ps1), so a checkout and get's download share one layout:
`installer/` next to `chrome/`.

`install.sh [--parts …] [--all-profiles | profile]` makes the profile's `chrome/` a real
directory, symlinks `chrome/classic` to the repo (edits are live after a Firefox restart)
and generates `userChrome.css` (plus `userContent.css` unless core-only) as import lists.
Re-run to switch parts. It backs up any `chrome/` it didn't generate, and appends
`toolkit.legacyUserProfileCustomizations.stylesheets` to `user.js` unless it is already on
(the last uncommented user.js line decides, otherwise prefs.js). It finds profiles on
Linux, macOS and Windows (Git Bash; Microsoft Store Firefox is searched last). With
several `[Install…]` sections it picks the newest `prefs.js`; `--all-profiles` installs
into every profile. On Windows it tries a symlink, then a junction, then a copy (not
live). WSL isn't supported. Before changing anything it prints a per-profile plan
(`plan_install` / `plan_uninstall`, `Show-*Plan` in ps1: keep them in step with the real
actions) and asks; `--yes`/`-Yes` skips that. install.sh asks on `/dev/tty` (stdin is the
script under `curl | bash`); install.ps1 reads stdin when redirected. Stopping before any
profile changed (a decline, no one to ask, an error before the question, or Ctrl+C) exits
**3** in install.sh, through one EXIT trap that `committed=1` after the yes disarms (an
`INT` trap turns Ctrl+C into a plain exit, which the EXIT trap can still change; `page()`
swaps it for a no-op trap while the pager runs, since Ctrl+C in less only stops a search);
errors after the yes exit 1. install.ps1 can't `exit`: on the same cases it calls the
hidden `-OnDecline` scriptblock from one `finally` around everything up to `Confirm-Run`
(a `catch` doesn't run on Ctrl+C), then returns on no (exit code 0) or rethrows. Only
get.sh/get.ps1 act on it: they put back the download they just replaced (`.previous`) or
remove a first one, since the profile links into it; if a move fails, the new version
stays in place (never no folder). get.ps1's callback runs at most once. A direct installer
run never rolls back. When installing (not uninstalling), `review` / `Invoke-Review` first
offers once to page the installer (`y`) and, if get kept the replaced download in
`<download>/.previous`, the changes since then (`d`: `diff -ru` in bash, `Get-LineDiff`, a
case-sensitive LCS diff, in ps1). Tests pass `--yes`/`-Yes` everywhere except the question
scenarios; those answer every question, the view one included.

- install.sh: **bash 3.2** compatible (macOS). No `mapfile` or other bash 4 features.
- install.ps1 mirrors install.sh: same profile choice, backups, user.js line and exact
  `GENERATED by install.sh` header, so each recognises the other's output. It must stay
  **PowerShell 5.1** compatible and **never `exit`** (get.ps1 runs it as a scriptblock).
  **Never `Remove-Item -Recurse` a junction** (5.1 deletes the target's files); use
  `Remove-LinkOrDir`. Resolve user-typed paths (`-Source`, `-ProfilePath`) with
  `Resolve-UserPath`, not `[IO.Path]::GetFullPath` (it ignores `cd`).
- get.sh/get.ps1 download the main archive (installers, uninstallers, `chrome/` only, in the
  repo layout) into the fixed `~/.local/share/classic-firefox` /
  `%LOCALAPPDATA%\classic-firefox`, so the profile link survives updates, then run the
  installer with all options passed on. get.ps1 reads the zip entry by entry (`reference/`
  paths exceed 260 chars). `CLASSIC_FIREFOX_ARCHIVE` overrides the URL for testing.
- The root `get.sh`/`get.ps1` only fetch and run `installer/get.*` (the one-line URLs
  before the move). Keep them small; their tests fake `curl` / `Invoke-RestMethod`.
- `--uninstall` removes the `classic` link (the link only, never through it), the generated
  files and an empty `chrome/`, restores the newest backups, and deletes get's download
  folder unless a profile still links into it. It leaves the stylesheets pref alone.

## Nova gating and the snapshot

Firefox 161 switches designs with `@media (not) -moz-pref("browser.nova.enabled")`. Nova
tokens also sit in `@layer tokens-*-nova`. The pref, and very likely the classic branches,
will be removed, so `reference/161/` is the only record of classic values. **Never delete
it.** It covers all 100 CSS files in both omni.ja trees that mention the pref.

- `reference/161/<file>.css`: only the gated blocks, each headed CLASSIC/NOVA with its
  source line and selector chain.
- `reference/161/full_<file>.css`: the complete file. Line numbers in `chrome/classic/*.css`
  comments refer to these.

Installed Firefox: `/usr/lib/firefox`. `browser/omni.ja` and `omni.ja` are zips with a
prepended header (`unzip` warns but works).

## Core rule: Nova layout, classic look

Classic sizes don't fit Nova's 50px collapsed strip (161 with `browser.nova.enabled=false`
clips favicons and overlaps the mute icon). So **never restore sizing or spacing tokens**.
Restore only visuals: radii, colours, borders, shadows, the selected-tab treatment, the
container stripe, tab groups. Keep `SIZING` in token_diff.py up to date (both generators
skip it).

- **Horizontal tabs exception**: the strip is 44px in both designs, so `horizontal-tabs.css`
  hand-sets classic tab sizing under `@media not -moz-pref("sidebar.verticalTabs")`. Those
  tokens stay in `SIZING`.
- **Extended**: same rule. `token_diff.py --no-spacing` also skips `SPACING_RE` tokens.
  Exception: padding that belongs to a restored bordered box (trust panel inner boxes,
  sidebar `moz-card`).
- Work within Nova's geometry. Example: Nova's 1px transparent `.tab-background` border is
  kept (removing it resizes tabs), so the container stripe uses -1px margins.

## Token generation

Chrome loads `tokens-shared` + `tokens-platform`; in-content pages load `tokens-shared` +
`tokens-brand`. A classic value often comes from a different file than Nova's override, so
`token_cascade.py` re-emits every classic declaration of each Nova-touched token from the
files that document type loads, in cascade order (including the classic forced-colors and
prefers-contrast branches). Selectors are `:where()`-wrapped, so hand-written overrides with
real specificity win. Component token files (panel-list, moz-toggle, urlbarview, …) go
through `token_diff.py` into tokens-extended.css.

## Override mechanics

- **User `!important` beats all author CSS**, including inline styles and `@layer`. Every
  override needs `!important`. Nesting works.
- Shadow DOM: set tokens on the host element (e.g. `.urlbar`); user `!important` beats
  `:host`. User-sheet rules match inside shadow trees, but `:root`-prefixed selectors stop
  at the boundary, hence token_diff's bare host selectors (`file.css=HOST` in build-tokens.sh).
- **userContent.css applies to every website**: every content rule must sit inside
  `@-moz-document url-prefix("about:"…)`. A site's own `--text-color` etc. must never change.
- `-moz-pref()` media queries work in user sheets (`sidebar.revamp`, `sidebar.visibility`, …).

## Theme safety

The AMOLED theme sets only toolbar, frame, field, popup, tab-line and loading colours, and
a blanket `:root { --x: … !important }` would beat it. So:

1. Theme-settable tokens (`THEMED` in token_diff.py) apply only under
   `:root:not([style*="--token:"])` (the colon avoids prefix collisions).
2. Tokens that browser CSS redefines under `:root[lwtheme]` (`LWT_SCOPED`) apply only under
   `:root:is([theme-in-app], :not([lwtheme]))`.
3. `forced-colors` and `prefers-contrast` branches stay as Firefox ships them.

## Verifying

- Installer changes: `bash installer/tests/test-install.sh` and
  `pwsh installer/tests/test-install.ps1` (fake archive, throwaway HOME/APPDATA). Add a
  scenario for every bug fixed. Only CI covers Windows junctions and PowerShell 5.1.
- Parse check: inline each sheet into an HTML page whose script walks `sheet.cssRules` and
  lists source `!important` properties that were dropped, then
  `firefox --headless --no-remote --profile <scratch> --screenshot out.png file://…`.
- about: pages: install into a scratch profile (`./installer/install.sh --parts all <dir>`
  plus the stylesheets pref in `user.js`), screenshot, compare with `browser.nova.enabled=false`.
- Headless can't capture browser chrome. The user sends screenshots from their real
  browser; compare against Nova (the default) and `browser.nova.enabled=false`.
- Check list. Vertical: collapsed strip (favicon centred, mute overlay, pinned, container,
  tab groups, close button: a quick favicon click switches tabs, the button appears after
  1000ms and closes the tab), expanded/expand-on-hover, selected tab, sidebar panel, urlbar,
  light/dark/lwtheme. Horizontal: strip height, close-button shrink, audio button, group
  chip and line, split view, compact. Extended: urlbar dropdown, app menu, trust panel,
  downloads, containers, findbar, infobar, sidebar panels, about:preferences,
  about:privatebrowsing (in and outside a private window).

## Known gaps (accepted)

- The open urlbar dropdown keeps Nova's joint-background geometry.
- The content-area frame keeps Nova's border and shape, with the classic 8px radius.
- Structural Nova redesigns keep Nova's layout with classic colours and shapes: trust panel
  card and shield, app-menu update banner, Nova FxA label, downloads blocked subview,
  about:addons card messages, about:privatebrowsing, about:welcome, new tab page (tokens only).
- The extension popup body keeps Nova's 24px radius (can't be scoped from userContent.css).
- The selected open-tab row in the sidebar keeps Nova's look.
- The `--color-*` palette is restored globally; Nova-only shades remain.

## Deliberate behaviour changes

- Collapsed vertical strip: the close button appears and takes clicks only after a 1000ms
  hover (Firefox hides it with opacity only, so it caught clicks meant for the favicon).
  Trade-offs: closing tabs one after another waits 1000ms each time (the next tab slides
  under the pointer); touch/pen without hover can't tap it (middle-click, Ctrl+W and the
  context menu still close tabs).

## After a Firefox update

Run `tools/extract-reference.sh` and diff the new `full_*` files against `reference/161/`
for renamed tokens and selectors. Keep generating tokens from 161.

## Commit messages

Never commit or push. The user commits and asks for a message. Keep it compact: a subject
with a `feat:`/`fix:`/`docs:`/`chore:` prefix (the main change decides for mixed commits),
then a few brief bullets on what changed and why. A doc update or other simple change gets
a one-line subject only. No `Co-Authored-By` or other attribution. For a small change (a
doc edit, a one-file fix), include the message at the end of your reply without waiting to
be asked.
