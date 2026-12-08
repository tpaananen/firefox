# Classic Firefox on forced Nova

`userChrome.css` and `userContent.css` that bring back the classic (2026, pre-Nova) look
of Firefox once Nova is forced on (December 2026). It comes in two parts that install
separately or together:

- **core**: tabs (vertical, including the narrow collapsed strip, and horizontal), the
  sidebar frame, toolbar buttons and the closed urlbar. One deliberate change: in the
  collapsed vertical strip the tab close button appears only after you rest the pointer
  on a tab for 1 s, so a quick click on an icon switches tabs instead of closing them
  (touch can't reach it; middle-click or Ctrl+W still close).
- **extended**: popups and panels (urlbar dropdown, app menu, trust panel, downloads,
  container colours), the findbar, infobars, sidebar panel pages, and in-content pages
  such as about:preferences, through `userContent.css`.

This work started because vertical tabs in Minimal are completely unusable with Nova's native style. Restoring the classic look is how this project makes vertical tabs usable again.

## Quick install

1. In Firefox, open `about:config`, accept the warning, search for
   `toolkit.legacyUserProfileCustomizations.stylesheets` and set it to `true`
   (double-click it). Without it Firefox ignores custom styles.
2. Close Firefox.
3. Paste one line into a terminal.

   **Linux and macOS** (Terminal):

   ```sh
   curl -fsSL https://github.com/tpaananen/firefox/releases/latest/download/get.sh | bash
   ```

   **Windows** (PowerShell, from the Start menu):

   ```powershell
   irm https://github.com/tpaananen/firefox/releases/latest/download/get.ps1 | iex
   ```

4. Start Firefox.

The installer finds your default profile, then:

- offers to show you its own script (`y`), and when updating, what changed since your last
  download (`d`, a diff of the installer and the styles). In the viewer, space shows the
  next page and `q` quits it and moves on; Enter skips the view.
- lists everything it will change (files, backups, the about:config setting) and asks
  _Install the Classic Firefox styles by applying the changes listed above? [y/N]_ before
  touching anything. If you skipped step 1, it adds the setting to the profile's `user.js`
  for you. Answering `n` during an update keeps the version you had.
- points out `browser.nova.enabled` if the profile sets it to `false`. The styles are made
  for Firefox's default (new) design, so reset that preference to its default (`true`) in
  about:config. The installer leaves it alone.

To **update**, close Firefox and run the same line again. To skip the questions (scripts,
CI), add `--yes` or `-y` (Windows: `-Yes`); without a terminal to ask on, the installer
stops unless you do.

### Check that it found the right profile

Before you answer `y`, compare the folder on the installer's `== …` line with the profile
your Firefox actually uses:

1. Before closing Firefox (or start it again, then close it before answering), open
   `about:profiles`. The profile in use says _This is the profile in use and it cannot be
   deleted_. Its **Root Directory** is the path to compare.
2. If the `== …` line shows a different folder, answer `n` and run the installer again
   with that path (see below). If you use several profiles, `--all-profiles` (Windows:
   `-AllProfiles`) lists and installs into all of them.

If several Firefox installs (release, ESR, Nightly, …) each have a default profile, the
installer picks the most recently used one and lists the others above the plan.

Only the core part (tabs, sidebar, toolbars), or a specific profile:

```sh
# core only
curl -fsSL https://github.com/tpaananen/firefox/releases/latest/download/get.sh | bash -s -- --parts core

# a specific profile
curl -fsSL https://github.com/tpaananen/firefox/releases/latest/download/get.sh | bash -s -- ~/path/to/profile
```

```powershell
# core only
& ([scriptblock]::Create((irm https://github.com/tpaananen/firefox/releases/latest/download/get.ps1))) -Parts core

# a specific profile
& ([scriptblock]::Create((irm https://github.com/tpaananen/firefox/releases/latest/download/get.ps1))) -ProfilePath C:\path\to\profile
```

The PowerShell lines look odd because `irm … | iex` can't pass options to the script. So
`irm` downloads the installer as text, `[scriptblock]::Create(…)` turns that text into a
block of code (a scriptblock, PowerShell's name for a function without a name), and `&`
runs it with the options you add after it.

The one-liners install a release, not the newest commit: the scripts and the archive they
download come from a tagged [GitHub release](https://github.com/tpaananen/firefox/releases),
and the script checks the archive's SHA-256 before unpacking it.

**Which release you get depends on your Firefox.** Releases are numbered after the Firefox
major they were made for (`v161.x.y` for Firefox 161), and not every Firefox gets one. The
installer reads the Firefox version your profile last ran with (`compatibility.ini`, so start
Firefox once first) and installs the newest release whose major is not above yours: Firefox
162 gets `v161.x.y` if there is no `v162`, Firefox 164 gets `v163.x.y`. It tells you which one
it picked. If it can't read the version it installs the latest release and warns. With
several profiles (`--all-profiles`) the most recently used one decides, since a profile
nobody has opened for years keeps its old version.

- **Firefox older than 157 is refused** and nothing is changed: Nova became the default in
  157, and these styles only make sense on top of it.
- Firefox 157-160 is older than the first release (`v161`): you get `v161.0.0` with a
  warning. The styles come from Firefox 161's own code and are untested on those versions.
- To install an exact version (a stable one, or a preview such as `v161.1.0-preview.1`,
  which is a pre-release and never picked automatically), add `--version`:

  ```sh
  curl -fsSL https://github.com/tpaananen/firefox/releases/latest/download/get.sh | bash -s -- --version v161.0.0
  ```

  ```powershell
  & ([scriptblock]::Create((irm https://github.com/tpaananen/firefox/releases/latest/download/get.ps1))) -Version v161.0.0
  ```

  Running a stable release's own `download/<tag>/get.sh` URL without `--version` picks
  from the releases up to that one (it knows no newer ones); only a preview's script
  installs itself.

The files are kept in `~/.local/share/classic-firefox` (Windows:
`%LOCALAPPDATA%\classic-firefox`) and linked into the profile. On macOS the terminal
needs Full Disk Access first (see [Platforms](#platforms)).

## Uninstall

The uninstaller is already on your computer (it came with the install), so it works
without an internet connection.

> [!WARNING]
> Back up your own changes first. After listing them and asking, the uninstaller deletes:
>
> - `userChrome.css` and `userContent.css` in the profile's `chrome` folder, including
>   any rules you added to them yourself;
> - the downloaded folder (`~/.local/share/classic-firefox`, Windows:
>   `%LOCALAPPDATA%\classic-firefox`), including any edits you made to its files.
>
> Other files you put in the `chrome` folder are left alone. Deleting the folder by hand
> (see the end of this section) removes everything in it.

1. Close Firefox.
2. Run the line for your system.

   **Linux and macOS:**

   ```sh
   ~/.local/share/classic-firefox/installer/uninstall.sh
   ```

   If you set `XDG_DATA_HOME`, the folder is `$XDG_DATA_HOME/classic-firefox`.

   **Windows** (PowerShell):

   ```powershell
   powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\classic-firefox\installer\uninstall.ps1"
   ```

   Downloaded before the installers moved into `installer/`? Then the file is directly in
   the `classic-firefox` folder (`uninstall.sh` / `uninstall.ps1`), or run the install line
   again first to update.

   From a git clone, run `./installer/uninstall.sh` (or `installer\install.ps1 -Uninstall`)
   in the clone instead.

3. Start Firefox. It looks like plain Firefox again.

It removes the files the installer put in your profile's `chrome` folder and brings
back anything the installer had moved aside (your own `chrome` folder or
`userContent.css`). It deletes the downloaded files too, unless another profile in
Firefox's profile list (about:profiles) still uses them. If you installed into several profiles, add `--all-profiles` (Windows:
`-AllProfiles`), or give a profile path as when installing.

The `toolkit.legacyUserProfileCustomizations.stylesheets` setting stays on, which is
harmless. To turn it off, set it to `false` in `about:config`, and remove its line
from the profile's `user.js` if it's there.

**By hand**, if the scripts are gone: open `about:support`, click _Open Folder_ next to
_Profile Folder_, close Firefox and delete the `chrome` folder. If there's a
`chrome.backup-…` folder, rename it to `chrome` to get your old customisations back.

## How it works

Firefox 161 gates its redesign behind `@media -moz-pref("browser.nova.enabled")`.
When the pref goes away, the classic branches go with it, so this sheet carries the
classic values itself.

It does **not** bring back the classic *sizes*. Nova pins the collapsed vertical
strip at 50px, and the classic sizes (36px tabs, 24px buttons) no longer fit in it.
With `browser.nova.enabled=false` on 161 they clip favicons and overlap the audio
icons. So the layout stays Nova and the look is classic:

| File                               | What it restores                                                                                                                     |
| ---------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| `chrome/classic/tokens.css`        | Generated. Classic design tokens: radii (2/4/8px), the blue/cyan accent, the colour palette, button, toolbar, field and tab colours. |
| `chrome/classic/vertical-tabs.css` | Selected tab (flat fill and shadow instead of the gradient ring), container stripe, audio overlay, tab-group labels and colours.     |
| `chrome/classic/sidebar.css`       | `#sidebar` as a rounded card with shadow, instead of Nova's bordered box.                                                            |
| `chrome/classic/toolbars.css`      | Flat toolbox (no gradient), urlbar border and focus ring, private-browsing label, AMO-theme focus and link colours.                  |

Theme-safe: a token that a theme can set (`ThemeVariableMap`) is overridden only when
the active theme has not set it inline on `<html>` (`:root:not([style*="--token:"])`).
Tokens that browser CSS redefines for `[lwtheme]` are overridden only without a
third-party theme.

## Install from a clone

For editing the styles. From a git clone, run:

```sh
./installer/install.sh                          # both parts, default profile
./installer/install.sh --parts core             # tabs, sidebar, toolbars only
./installer/install.sh --parts extended         # popups, panels, in-content pages only
./installer/install.sh ~/path/to/profile        # a specific profile (see about:profiles)
./installer/install.sh --all-profiles           # every profile in profiles.ini
./installer/install.sh --yes                    # or -y: don't ask first (it lists the changes either way)
./installer/install.sh --help
```

Then restart Firefox. If `toolkit.legacyUserProfileCustomizations.stylesheets` isn't
already `true`, install.sh adds it to the profile's `user.js`.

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
  links). The profile is under `%APPDATA%\Mozilla\Firefox`, or for Firefox from the
  Microsoft Store under `%LOCALAPPDATA%\Packages\Mozilla.Firefox_*\LocalCache\Roaming\Mozilla\Firefox`
  (used when there is no normal install). A native symlink needs
  Developer Mode or an admin shell; without either it uses a directory junction. If both
  fail it copies the files and warns you, and then edits aren't live: re-run install.sh
  after every change. Without Git Bash, use `installer\install.ps1` instead, which takes
  the same options (`-Parts`, `-AllProfiles`, `-ProfilePath`) and uses a junction, falling
  back to a copy if that fails (then re-run it after every edit):
  `powershell -ExecutionPolicy Bypass -File installer\install.ps1 -Parts core`.

To install by hand instead, copy `chrome/` into the profile. Its `userChrome.css` and
`userContent.css` load both parts.

### Tests

The installers have tests that build a fake download and install into throwaway
profiles, so your real Firefox profiles are never touched:

```sh
bash installer/tests/test-install.sh  # install.sh, get.sh, uninstall.sh, build-release.sh
pwsh installer/tests/test-install.ps1 # install.ps1, get.ps1, uninstall.ps1 (any OS with PowerShell)
bash tools/tests/test-release.sh      # tools/release.sh
```

GitHub Actions runs them on Linux, macOS and Windows (including Windows PowerShell 5.1).

## Releasing

Only a tagged release is installable by the one-liners. Versions follow Firefox: the major
is the Firefox major the styles are for, so the first release is `v161.0.0`, fixes are
`v161.0.x`, additions `v161.x.0`, and `v162.0.0` is the first for Firefox 162.

Not every Firefox release gets a release here. A new Firefox major only gets one when it
breaks something these styles restore, and then the aim is to fix it. If nothing breaks,
the latest release keeps working and no new version appears, so the version number can
trail the Firefox you run. `tools/release.sh` cuts a release:

```sh
tools/release.sh                 # next patch (v161.0.0 for the first release)
tools/release.sh minor           # a feature release: v161.1.0
tools/release.sh v162.0.0        # a new Firefox major: always typed in full
tools/release.sh minor --preview # a preview: v161.1.0-preview.1, then .2, ...
tools/release.sh --dry-run       # check and build only, change nothing
tools/rerelease.sh v161.0.0      # redo a release whose workflow failed (see below)
```

It needs to run on `main`, clean and pushed. It runs the tests, builds the assets once as a
dry run, shows the commits since the last release and asks. Then it tags and pushes the tag;
`.github/workflows/release.yml` builds the assets (`tools/build-release.sh`) and publishes the
release. A preview becomes a GitHub pre-release. Only the newest line is maintained: once
`v163.0.0` exists, `release.sh` refuses `v161.x.y`, so Firefox 161 and 162 users keep the last
`v161` release.

A published release is never changed: to fix a bad one, release a new version. But when the
release workflow failed (tests red, publishing broke) and GitHub has no release for the tag,
nothing was installable, so fix the problem, commit and push it, and run
`tools/rerelease.sh vX.Y.Z`. It asks GitHub whether the tag has a release (refusing if it
does), then moves the tag to the current `main` and pushes it, so the workflow runs again on
the fixed commit. If the tag was already deleted, a plain `tools/release.sh vX.Y.Z` makes it
again. A fork needs its own repository name in `installer/get.*`,
`get.*` and this README.

## Extras

[`extras/autoconfig/`](extras/autoconfig/README.md): an optional, manual script for a Firefox bug
CSS can't fix (expand-on-hover sidebar staying open when the pointer leaves toward another
monitor). It needs root and is not installed by the installers.

## Make it your own

Fork this repo and change it to suit you. Forking gives you a copy you can edit freely,
and you can still pull in updates from the original later.

- Edit the styles in `chrome/classic/`. Start with `vertical-tabs.css` for tabs,
  `panels.css` for popups, and `chrome-extras.css` for the sidebar and small extras.
- Install your fork from its clone with `./installer/install.sh`, so your edits are live
  after a Firefox restart.
- Keep `core` and `extended` apart: put tab work in core and everything else in extended,
  so `--parts core` keeps its look.
- Before you share changes, run the tests in [Tests](#tests).

## Updating for newer Firefox

`reference/161/` is a snapshot of every Nova-gated CSS block, with both branches, plus
the full source files, taken from Firefox 161 while the classic branch still existed.

```sh
tools/extract-reference.sh   # snapshot the installed Firefox into reference/<version>/
tools/build-tokens.sh        # regenerate chrome/classic/tokens.css from reference/161
```

After a Firefox update, diff the new `reference/<version>/full_*` files against 161 to
find renamed tokens or selectors.

## License

[MPL-2.0](LICENSE), the same licence as Firefox. `reference/161/` holds Firefox's own CSS,
and the generated `chrome/classic/tokens*.css` files are derived from it.
