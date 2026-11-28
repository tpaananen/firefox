# Classic Firefox on forced Nova

`userChrome.css` and `userContent.css` that bring back the classic (2026, pre-Nova) look
of Firefox once Nova is forced on (December 2026). It comes in two parts that install
separately or together:

- **core**: tabs (vertical, including the narrow collapsed strip, and horizontal), the
  sidebar frame, toolbar buttons and the closed urlbar.
- **extended**: popups and panels (urlbar dropdown, app menu, trust panel, downloads,
  container colours), the findbar, infobars, sidebar panel pages, and in-content pages
  such as about:preferences, through `userContent.css`.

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

Run:

```sh
./install.sh                          # both parts, default profile
./install.sh --parts core             # tabs, sidebar, toolbars only
./install.sh --parts extended         # popups, panels, in-content pages only
./install.sh ~/path/to/profile        # a specific profile (see about:profiles)
./install.sh --all-profiles           # every profile in profiles.ini
./install.sh --help
```

In `about:config`, set `toolkit.legacyUserProfileCustomizations.stylesheets` to `true`
(install.sh reminds you if it isn't set), then restart Firefox.

What it does to the profile's `chrome/` directory:

- `chrome/classic` becomes a symlink to this repo, so edits are live: restart Firefox to
  see them.
- `userChrome.css` and, unless the part set is core, `userContent.css` are generated
  `@import` lists for the chosen parts. Re-run with a different `--parts` to switch.
- An existing `chrome/` that install.sh didn't generate is moved to
  `chrome.backup-<date>` first. So is your own `userContent.css`. A link from an older
  install (the whole `chrome/` pointing at the repo) is replaced.

Without a path it uses the default profile from `profiles.ini`. If several Firefox
installs (release, ESR, Nightly, …) each have their own default, it picks the most
recently used one and lists the others. `--all-profiles` skips that choice and installs
into every profile listed (combine it with `--parts` as usual). Profiles whose directory
no longer exists are skipped.

### Platforms

- **Linux**: `~/.config/mozilla/firefox` or `~/.mozilla/firefox`.
- **macOS**: `~/Library/Application Support/Firefox`. Your terminal app (Terminal,
  iTerm, VS Code, …) needs Full Disk Access (System Settings > Privacy & Security >
  Full Disk Access) to read it. Restart the terminal after granting it.
- **Windows**: run it from Git Bash (WSL isn't supported, because Windows can't read its
  links). The profile is under `%APPDATA%\Mozilla\Firefox`. A native symlink needs
  Developer Mode or an admin shell; without either it uses a directory junction. If both
  fail it copies the files and warns you, and then edits aren't live: re-run install.sh
  after every change.

To install by hand instead, copy `chrome/` into the profile. Its `userChrome.css` and
`userContent.css` load both parts.

## Updating for newer Firefox

`reference/161/` is a snapshot of every Nova-gated CSS block, with both branches, plus
the full source files, taken from Firefox 161 while the classic branch still existed.

```sh
tools/extract-reference.sh   # snapshot the installed Firefox into reference/<version>/
tools/build-tokens.sh        # regenerate chrome/classic/tokens.css from reference/161
```

After a Firefox update, diff the new `reference/<version>/full_*` files against 161 to
find renamed tokens or selectors.
