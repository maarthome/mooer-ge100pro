#!/usr/bin/env bash
# Send the built Neuralrack.lv2 bundle to all three devices.
set -e
BUNDLE=/home/maart/git/NeuralRack/bin/Neuralrack.lv2
[ -d "$BUNDLE" ] || { echo "Not built yet: $BUNDLE"; exit 1; }

echo "==> pi-Stomp"
scp -r "$BUNDLE" pistomp@pistomp.local:/home/pistomp/.lv2/.
echo "==> Zynthian"
scp -r "$BUNDLE" root@zynthian.local:/zynthian/zynthian-plugins/lv2/.
echo "==> pipedal"
scp -r "$BUNDLE" root@pipedal.local:/usr/lib/lv2/.
echo "==> Done - restart mod-ui on the pi-Stomp to pick up the new GUI:"
echo "    ssh pistomp@pistomp.local sudo systemctl restart mod-ui.service"
