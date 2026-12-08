# Autoconfig extra: collapse the sidebar when the pointer leaves the window

Optional and manual. Not touched by the installers or releases. The stylesheets do not depend on it.

**Problem:** with vertical tabs and "Expand sidebar on hover", the sidebar can stay expanded when the
pointer leaves the window across the sidebar edge toward another monitor (seen on KDE Plasma/Wayland;
Firefox bug [1985692](https://bugzilla.mozilla.org/show_bug.cgi?id=1985692)). CSS can't fix it, so this
small script does, through Firefox's autoconfig. It only acts when `sidebar.visibility` is
`expand-on-hover`.

**Read `config.js` first.** It runs with full privileges in every profile of that Firefox install.
Installing needs root. A package update may remove or overwrite the files; copy them again then.

## Install (Linux)

Run from the root of this repo. The commands use no shell-specific syntax, so they work in
bash, zsh and fish. They assume Firefox is in `/usr/lib/firefox`; if yours is elsewhere
(check with `readlink -f $(which firefox)`, or look for `application.ini`), change that path.

```sh
sudo install -Dm644 extras/autoconfig/autoconfig.js /usr/lib/firefox/defaults/pref/autoconfig.js
sudo install -Dm644 extras/autoconfig/config.js /usr/lib/firefox/config.js
```

Restart Firefox. On other systems copy the same two files into the Firefox application folder
(macOS: `Firefox.app/Contents/Resources/`, Windows: `C:\Program Files\Mozilla Firefox\`), keeping
`defaults/pref/` for `autoconfig.js`.

## Uninstall

```sh
sudo rm /usr/lib/firefox/defaults/pref/autoconfig.js /usr/lib/firefox/config.js
```

If another autoconfig is already installed, merge by hand instead of overwriting.
