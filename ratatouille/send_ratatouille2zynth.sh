#!/usr/bin/env bash
set -e
# Bundle path is derived from this script's own location, so the repo can
# live anywhere (e.g. ~/git or ~/git/maarthome) without edits.
BUNDLE="$(dirname "$(readlink -f "$0")")/bin/Ratatouille.lv2"
[ -d "$BUNDLE" ] || { echo "Not built yet: $BUNDLE"; exit 1; }
scp -r "$BUNDLE" root@zynthian.local:/zynthian/zynthian-plugins/lv2/.
