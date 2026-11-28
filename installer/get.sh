#!/usr/bin/env bash
# One-line installer for Linux and macOS, no git needed. Use the get.sh of a release (the
# copy in the repository is not installable by itself):
#   curl -fsSL https://github.com/tpaananen/firefox/releases/latest/download/get.sh | bash
#   curl -fsSL https://github.com/tpaananen/firefox/releases/latest/download/get.sh | bash -s -- --parts core
#   curl -fsSL https://github.com/tpaananen/firefox/releases/latest/download/get.sh | bash -s -- --version v161.0.0
# It installs the release that fits the Firefox the profile last ran with (the newest
# release whose major is not above Firefox's; see README), refuses Firefox older than 157
# (before the Nova design was the default), and installs exactly TAG with --version TAG
# (previews too). tools/build-release.sh bakes the release tag, the list of releases
# and the archive's SHA-256 into the release's copy. It downloads that release's
# classic-firefox.tar.gz, checks the hash, unpacks installer/install.sh, installer/uninstall.sh and chrome/ into
# ${XDG_DATA_HOME:-~/.local/share}/classic-firefox and runs install.sh from there, passing
# every argument on (--parts, --all-profiles, -y/--yes, a profile path). Run it again to
# update. install.sh lists its changes and asks first (on the terminal, not stdin).
# The unbaked copy in the repository (and the old raw .../main/installer/get.sh URL) fetches
# the latest release's get.sh and runs that with the same arguments.
# CLASSIC_FIREFOX_ARCHIVE=<url or local .tar.gz> overrides the download (forks, testing);
# CLASSIC_FIREFOX_SHA256=<hash> checks it.
# Everything sits in main() so a half-downloaded script never runs.
set -euo pipefail

# Text of a URL (curl, else wget); fails when it can't be fetched.
fetch_text() {
  if command -v curl >/dev/null; then curl -fsSL "$1"
  elif command -v wget >/dev/null; then wget -qO- "$1"
  else echo "need curl or wget" >&2; return 1; fi
}

# Run another release's get.sh (baked with its own checksum) in place of this one.
# --version pins it, so it never hands over again.
delegate() {
  local tag=$1 url script
  shift
  url=https://github.com/tpaananen/firefox/releases/download/$tag/get.sh
  script=$(fetch_text "$url") && [ -n "$script" ] || { echo "no release $tag ($url could not be downloaded)" >&2; exit 1; }
  exec bash -c "$script" get.sh --version "$tag" "$@"
}

main() {
  # Baked in by tools/build-release.sh. Unbaked values look like @...@, and are tested with
  # a pattern, since the baking would replace the placeholder text itself.
  local version=@VERSION@ sha256=@SHA256_TGZ@ releases="@RELEASES@"
  local min_firefox=157  # Firefox 157 made the Nova design the default (see README)
  local archive=${CLASSIC_FIREFOX_ARCHIVE:-}
  local override=$archive want= args=() orig=()
  orig=("$@")
  while [ $# -gt 0 ]; do
    case $1 in
      --version) want=${2:-}; [ -n "$want" ] || { echo "--version needs a value, like v161.0.0" >&2; exit 1; }; shift 2 ;;
      --version=*) want=${1#*=}; shift ;;
      *) args+=("$1"); shift ;;
    esac
  done
  set -- ${args[@]+"${args[@]}"}
  if [ -n "$want" ]; then
    want=v${want#v}
    [[ $want =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[a-z]+\.[0-9]+)?$ ]] || { echo "--version $want is not a version like v161.0.0" >&2; exit 1; }
  fi
  local dest="${XDG_DATA_HOME:-$HOME/.local/share}/classic-firefox"
  local top actual pick=$version major=
  if [ -n "$archive" ]; then
    sha256=${CLASSIC_FIREFOX_SHA256:-}
  else
    case $version in
      @*@)
        # Not a release copy: hand over to the latest release's (baked, so no loop).
        local url=https://github.com/tpaananen/firefox/releases/latest/download/get.sh script
        echo "this is not a release copy of get.sh; using the latest release's: $url"
        if command -v curl >/dev/null; then script=$(curl -fsSL "$url") || script=
        elif command -v wget >/dev/null; then script=$(wget -qO- "$url") || script=
        else echo "need curl or wget" >&2; exit 1; fi
        [ -n "$script" ] || { echo "could not download $url" >&2; exit 1; }
        exec bash -c "$script" get.sh ${orig[@]+"${orig[@]}"} ;;
    esac
    # --version TAG: exactly that release (this script, or that release's own).
    [ -z "$want" ] || [ "$want" = "$version" ] || delegate "$want" "$@"
    archive=https://github.com/tpaananen/firefox/releases/download/$version/classic-firefox.tar.gz
  fi
  tmp=$(mktemp -d)  # global: the EXIT trap runs after main returns
  trap 'rm -rf "$tmp"' EXIT

  echo "downloading $archive"
  if [ -f "$archive" ]; then
    cp "$archive" "$tmp/a.tar.gz"
  elif command -v curl >/dev/null; then
    curl -fsSL "$archive" -o "$tmp/a.tar.gz"
  elif command -v wget >/dev/null; then
    wget -qO "$tmp/a.tar.gz" "$archive"
  else
    echo "need curl or wget" >&2; exit 1
  fi

  if [ -n "$sha256" ]; then
    if command -v sha256sum >/dev/null; then actual=$(sha256sum "$tmp/a.tar.gz" | cut -d' ' -f1)
    elif command -v shasum >/dev/null; then actual=$(shasum -a 256 "$tmp/a.tar.gz" | cut -d' ' -f1)
    else echo "need sha256sum or shasum to check the download" >&2; exit 1; fi
    sha256=$(printf %s "$sha256" | tr 'A-F' 'a-f')
    [ "$actual" = "$sha256" ] || { echo "checksum mismatch: expected $sha256, got $actual; nothing installed" >&2; exit 1; }
  fi

  # The archive's top directory (classic-firefox/); only install.sh, chrome/ and (if
  # present) uninstall.sh are needed (an override may be a full repository archive).
  # The download keeps the repo layout: install.sh finds chrome/ next to its installer/.
  top=$(tar -tzf "$tmp/a.tar.gz" | sed -n '1s|/.*||p')
  [ -n "$top" ] || { echo "empty or unreadable archive" >&2; exit 1; }
  mkdir "$tmp/x"
  tar -xzf "$tmp/a.tar.gz" -C "$tmp/x" --strip-components=1 "$top/installer/install.sh" "$top/chrome" 2>/dev/null ||
    { echo "archive is missing installer/install.sh or chrome/ (an older layout?)" >&2; exit 1; }
  # Optional: forks may leave it out.
  tar -xzf "$tmp/a.tar.gz" -C "$tmp/x" --strip-components=1 "$top/installer/uninstall.sh" 2>/dev/null || true
  [ -f "$tmp/x/installer/install.sh" ] && [ -d "$tmp/x/chrome/classic" ] || { echo "archive is missing installer/install.sh or chrome/" >&2; exit 1; }

  # Which release fits the profile's Firefox? Decided before $dest is touched. Only for a
  # stable release's script without --version or an archive override; a preview's script
  # installs itself.
  if [ -z "$want" ] && [ -z "$override" ]; then
    case $version in *-*) ;; *)
      major=$(bash "$tmp/x/installer/install.sh" --print-firefox-major "$@" 2>/dev/null) || major=
      if [ -z "$major" ]; then
        echo "warning: could not tell which Firefox the profile runs; installing $version" >&2
      elif [ "$major" -lt "$min_firefox" ]; then
        echo "Firefox $major is too old: these styles need Firefox $min_firefox or newer (where the Nova design became the default). Nothing installed. --version <tag> installs a release anyway." >&2
        exit 1
      else
        local t tm best= oldest=
        for t in $releases; do  # oldest first
          tm=${t#v}; tm=${tm%%.*}
          [ -n "$oldest" ] || oldest=$t
          if [ "$tm" -le "$major" ]; then best=$t; fi
        done
        if [ -n "$best" ]; then
          pick=$best
          echo "Firefox $major detected: installing $pick (the newest release made for Firefox $major or older)"
        elif [ -n "$oldest" ]; then
          pick=$oldest
          echo "warning: Firefox $major is older than the oldest release (made for Firefox ${oldest#v}); installing $pick, which is untested on it" >&2
        fi
      fi ;;
    esac
    if [ "$pick" != "$version" ]; then rm -rf "$tmp"; delegate "$pick" "$@"; fi
  fi

  # Same path every time, so the profile's chrome/classic link survives updates.
  mkdir -p "$(dirname "$dest")"
  rm -rf "$dest.new"
  mv "$tmp/x" "$dest.new"
  # Keep the replaced download in .previous, so install.sh can show what changed. The
  # glob skips dotfiles, so the older .previous isn't nested inside; an empty folder's
  # unexpanded glob fails -e.
  if [ -d "$dest" ]; then
    mkdir "$dest.new/.previous"
    for item in "$dest"/*; do [ -e "$item" ] && cp -R "$item" "$dest.new/.previous/"; done
  fi
  rm -rf "$dest"
  mv "$dest.new" "$dest"
  echo "installed files to $dest (run this command again to update)"

  # 3: install.sh stopped before changing any profile (declined, no one to ask, or an error
  # before the question). The profile links into $dest, so put back what was there before
  # this run: the earlier download, or nothing. If a step fails, $dest keeps the new
  # version rather than vanishing (that would break the profile's link). Done here, not in
  # install.sh: Git Bash keeps install.sh open while it runs.
  local status=0
  bash "$dest/installer/install.sh" "$@" || status=$?
  if [ "$status" -eq 3 ]; then
    if [ -d "$dest/.previous" ]; then
      local still="could not restore the earlier download; the new version is still in $dest: run get.sh again"
      rm -rf "$dest.declined"
      if ! mv "$dest" "$dest.declined"; then
        echo "$still" >&2
      elif mv "$dest.declined/.previous" "$dest"; then
        rm -rf "$dest.declined"
        echo "kept the earlier download in $dest"
      elif mv "$dest.declined" "$dest"; then
        echo "$still" >&2
      else
        echo "could not restore the earlier download; the new version is in $dest.declined: rename it to $dest" >&2
      fi
    else
      rm -rf "$dest"
      echo "removed the new download in $dest"
    fi
    exit 1
  fi
  exit "$status"
}

main "$@"
