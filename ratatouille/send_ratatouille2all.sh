#!/usr/bin/env bash
# Send the built Ratatouille.lv2 bundle to all three devices.
set -e
BUNDLE=/home/maart/git/Ratatouille.lv2/bin/Ratatouille.lv2
[ -d "$BUNDLE" ] || { echo "Not built yet: $BUNDLE"; exit 1; }

echo "==> pi-Stomp"
scp -r "$BUNDLE" pistomp@pistomp.local:/home/pistomp/.lv2/.
echo "==> Zynthian"
scp -r "$BUNDLE" root@zynthian.local:/zynthian/zynthian-plugins/lv2/.
echo "==> pipedal"
scp -r "$BUNDLE" root@pipedal.local:/usr/lib/lv2/.
echo "==> Done"
