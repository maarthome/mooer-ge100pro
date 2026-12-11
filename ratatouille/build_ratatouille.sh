#!/usr/bin/env bash
# Build Ratatouille.lv2 on the Pi 5 (trixie, aarch64).
# Run from inside ~/git/Ratatouille.lv2
set -e

cd "$(dirname "$(readlink -f "$0")")"

echo "==> Updating source"
git pull --ff-only || echo "    (no fast-forward pull - continuing with current checkout)"
git submodule update --init --recursive --jobs 4

echo "==> Building LV2"
# Single goal on purpose: the makefile branches on whether 'lv2' is in the goal
# list, and it sets .NOTPARALLEL, so -j does nothing here.
make lv2

echo "==> Installing into ~/.lv2"
make install

echo "==> Done"
ls -la bin/Ratatouille.lv2
