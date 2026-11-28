#!/usr/bin/env bash
# Remove the classic styles from a Firefox profile (Linux, macOS, Git Bash):
#   installer/uninstall.sh [-y|--yes] [--all-profiles | /path/to/profile]
# Removes what install.sh generated, restores the chrome/ or userContent.css it backed
# up, and deletes get.sh's download folder once no profile uses it. Works offline.
exec bash "$(dirname "$0")/install.sh" --uninstall "$@"
