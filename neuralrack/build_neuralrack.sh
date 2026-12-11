#!/usr/bin/env bash
# Build NeuralRack on the Pi 5 from maarthome/NeuralRack, branch My_Additions,
# which adds a MOD GUI on top of upstream's native X11 UI.
# Run from inside ~/git/NeuralRack
set -e

cd "$(dirname "$(readlink -f "$0")")"

FORK=https://github.com/maarthome/NeuralRack
UPSTREAM=https://github.com/brummer10/NeuralRack
BRANCH=My_Additions

echo "==> Pointing origin at the fork, keeping brummer10 as 'upstream'"
git remote set-url origin "$FORK" 2>/dev/null || git remote add origin "$FORK"
git remote get-url upstream >/dev/null 2>&1 || git remote add upstream "$UPSTREAM"

echo "==> Fetching"
git fetch origin
git checkout -B "$BRANCH" "origin/$BRANCH"
git submodule update --init --recursive --jobs 4

echo "==> Building (modapp = MOD GUI + native X11 UI in one bundle)"
# brummer10's makefile sets .NOTPARALLEL and forces -j1, so -j does nothing.
make modapp

echo "==> Installing into ~/.lv2"
make install

echo "==> Bundle contents"
ls -la bin/Neuralrack.lv2
echo
echo "Expect: Neuralrack.so, Neuralrack_ui.so, NeuralRack.ttl, manifest.ttl,"
echo "        modgui.ttl and a modgui/ folder."
