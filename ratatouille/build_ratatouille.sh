#!/usr/bin/env bash
# Build Ratatouille.lv2 on the Pi 5 (trixie, aarch64).
# Run from inside ~/git/Ratatouille.lv2
set -e

cd "$(dirname "$(readlink -f "$0")")"

FORK=https://github.com/maarthome/Ratatouille.lv2
UPSTREAM=https://github.com/brummer10/Ratatouille.lv2
BRANCH=My_Additions

echo "==> Pointing origin at the fork, keeping brummer10 as 'upstream'"
git remote set-url origin "$FORK" 2>/dev/null || git remote add origin "$FORK"
git remote get-url upstream >/dev/null 2>&1 || git remote add upstream "$UPSTREAM"

echo "==> Fetching"
git fetch origin
git checkout -B "$BRANCH" "origin/$BRANCH"
git submodule update --init --recursive --jobs 4

echo "==> Building LV2"
# modapp = DSP + X11 UI + MOD GUI in one bundle (lv2 target omits the MOD GUI).
# Single goal on purpose, and .NOTPARALLEL means -j does nothing here.
make modapp

echo "==> Installing into ~/.lv2"
make install

echo "==> Done"
ls -la bin/Ratatouille.lv2
