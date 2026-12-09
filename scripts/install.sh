#!/bin/zsh
# Installs build/Flock.app as ~/Applications/Flock.app, quitting the running one first, and opens it.
# The app is replaced in place (same path, bundle identifier and signing identity), so its login item carries over:
# nothing is registered again.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/lib.sh

lock
first=true
[[ -d $app ]] && first=false
stop_app
place build/Flock.app
rm -rf $stage/Flock.app $stage/commit                          # a prepared update this build supersedes
if $first; then
  print "  note      Flock opens at login: turn it off in its settings"
fi
open $app
