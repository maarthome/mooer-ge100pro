#!/usr/bin/env bash
set -e
# Bundle path is derived from this script's own location, so the repo can
# live anywhere (e.g. ~/git or ~/git/maarthome) without edits.
BUNDLE="$(dirname "$(readlink -f "$0")")/bin/Ratatouille.lv2"
[ -d "$BUNDLE" ] || { echo "Not built yet: $BUNDLE"; exit 1; }

echo "==> pi-Stomp"
scp -r "$BUNDLE" pistomp@pistomp.local:/home/pistomp/.lv2/.
echo "==> Zynthian"
scp -r "$BUNDLE" root@zynthian.local:/zynthian/zynthian-plugins/lv2/.
echo "==> pipedal"
scp -r "$BUNDLE" root@pipedal.local:/usr/lib/lv2/.
echo "==> Done - restart mod-ui on the pi-Stomp to pick up GUI changes:"
echo "    ssh pistomp@pistomp.local sudo systemctl restart mod-ui.service"
