# Classic Firefox on forced Nova

`userChrome.css` that brings back the classic (2026, pre-Nova) look of Firefox's
always-visible chrome once Nova is forced on (December 2026). It covers vertical tabs
first (including the narrow, collapsed strip), then the sidebar, toolbar buttons and the
urlbar. Settings and other in-content pages are not styled.

## How it works

Firefox 161 gates its redesign behind `@media -moz-pref("browser.nova.enabled")`.
When the pref goes away, the classic branches go with it, so this sheet carries the
classic values itself.

It does **not** bring back the classic *sizes*. Nova pins the collapsed vertical
strip at 50px, and the classic sizes (36px tabs, 24px buttons) no longer fit in it.
With `browser.nova.enabled=false` on 161 they clip favicons and overlap the audio
icons. So the layout stays Nova and the look is classic:

| File | What it restores |
| --- | --- |
| `chrome/classic/tokens.css` | Generated. Classic design tokens: radii (2/4/8px), the blue/cyan accent, the colour palette, button, toolbar, field and tab colours. |
| `chrome/classic/vertical-tabs.css` | Selected tab (flat fill and shadow instead of the gradient ring), container stripe, audio overlay, tab-group labels and colours. |
| `chrome/classic/sidebar.css` | `#sidebar` as a rounded card with shadow, instead of Nova's bordered box. |
| `chrome/classic/toolbars.css` | Flat toolbox (no gradient), urlbar border and focus ring, private-browsing label, AMO-theme focus and link colours. |

Theme-safe: a token that a theme can set (`ThemeVariableMap`) is overridden only when
the active theme has not set it inline on `<html>` (`:root:not([style*="--token:"])`).
Tokens that browser CSS redefines for `[lwtheme]` are overridden only without a
third-party theme.

## Install

```sh
./install.sh            # links chrome/ into the default profile (moves an existing chrome/ aside)
./install.sh ~/path/to/profile
```

In `about:config`, set `toolkit.legacyUserProfileCustomizations.stylesheets` to `true`,
then restart Firefox.

## Updating for newer Firefox

`reference/161/` is a snapshot of every Nova-gated CSS block, with both branches, plus
the full source files, taken from Firefox 161 while the classic branch still existed.

```sh
tools/extract-reference.sh   # snapshot the installed Firefox into reference/<version>/
tools/build-tokens.sh        # regenerate chrome/classic/tokens.css from reference/161
```

After a Firefox update, diff the new `reference/<version>/full_*` files against 161 to
find renamed tokens or selectors.
