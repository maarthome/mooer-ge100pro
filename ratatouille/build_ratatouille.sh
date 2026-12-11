#!/usr/bin/env bash
# Build Ratatouille.lv2 on the Pi 5 (trixie, aarch64).
# Run from inside ~/git/Ratatouille.lv2
set -e

cd "$(dirname "$(readlink -f "$0")")"

echo "==> Updating source"
git pull --ff-only || echo "    (no fast-forward pull - continuing with current checkout)"
git submodule update --init --recursive --jobs 4

echo "==> Building LV2"
# modapp = DSP + X11 UI + MOD GUI in one bundle (lv2 target omits the MOD GUI).
# Single goal on purpose, and .NOTPARALLEL means -j does nothing here.
make modapp

echo "==> Installing into ~/.lv2"
make install

echo "==> Done"
ls -la bin/Ratatouille.lv2
