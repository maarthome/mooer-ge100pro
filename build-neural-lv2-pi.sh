#!/usr/bin/env bash
#
# build-neural-lv2-pi.sh - build neural amp modelling LV2 plugins on a
# Raspberry Pi 5 (trixie, aarch64) and deploy them to pi-Stomp / Zynthian / pipedal.
#
# Plugins:
#   nam           mikeoliphant/neural-amp-modeler-lv2  (NAM engine, MOD GUI, no X11 GUI)
#   neuralrack    brummer10/NeuralRack                 (native X11 GUI, 2 models + IR)
#   ratatouille   brummer10/Ratatouille.lv2            (native X11 GUI, 2 models + mixer)
#
# Usage:
#   ./build-neural-lv2-pi.sh nam
#   ./build-neural-lv2-pi.sh ratatouille --deploy pistomp,zynthian
#   ./build-neural-lv2-pi.sh all --deploy pistomp,zynthian,pipedal
#   ./build-neural-lv2-pi.sh nam --deps        # install build dependencies first
#
# Options:
#   --deploy LIST   comma list of: pistomp, zynthian, pipedal
#   --deps          apt install the build dependencies before building
#   --no-local      skip installing into ~/.lv2 on this Pi
#   --dry-run       print what would happen, change nothing
#
# Env:
#   JOBS=4          parallel jobs for the cmake build (brummer10 makefiles force -j1)
#   GITROOT=~/git   where the repos live
#   FRAMES=128      NAM WaveNet buffer optimisation - match your JACK period
#
set -euo pipefail

JOBS="${JOBS:-4}"
GITROOT="${GITROOT:-$HOME/git}"
FRAMES="${FRAMES:-128}"
LOCAL=1
DRYRUN=0
DEPS=0
DEPLOY=""
WHAT=""

PISTOMP_TARGET="pistomp@pistomp.local:/home/pistomp/.lv2/"
ZYNTHIAN_TARGET="root@zynthian.local:/zynthian/zynthian-plugins/lv2/"
PIPEDAL_TARGET="root@pipedal.local:/usr/lib/lv2/"

say()  { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\n\033[1;33m(!) %s\033[0m\n' "$*"; }
die()  { printf '\n\033[1;31m!!! %s\033[0m\n' "$*" >&2; exit 1; }
run()  { if [ "$DRYRUN" = 1 ]; then printf '   [dry-run] %s\n' "$*"; else eval "$@"; fi; }

while [ $# -gt 0 ]; do
  case "$1" in
    nam|neuralrack|ratatouille|all) WHAT="$1" ;;
    --deploy) DEPLOY="${2:?--deploy needs a list}"; shift ;;
    --deps)      DEPS=1 ;;
    --no-local)  LOCAL=0 ;;
    --dry-run)   DRYRUN=1 ;;
    -h|--help)   sed -n '3,30p' "$0"; exit 0 ;;
    *) die "Unknown argument: $1" ;;
  esac
  shift
done
[ -n "$WHAT" ] || die "Say what to build: nam | neuralrack | ratatouille | all"

# ------------------------------------------------------------------ sanity check
[ "$(uname -m)" = "aarch64" ] || warn "Not aarch64 - this script is meant for the Pi 5"
if [ -f /proc/device-tree/model ] && ! grep -qi "raspberry" /proc/device-tree/model; then
  warn "This does not look like a Raspberry Pi"
fi
case "$(hostname)" in
  pistomp*|zynthian*|pipedal*)
    die "You are on $(hostname) - build on the dev Pi and deploy from there, not here" ;;
esac

# ------------------------------------------------------------------ dependencies
if [ "$DEPS" = 1 ]; then
  say "Installing build dependencies"
  run "sudo apt update"
  run "sudo apt install -y build-essential cmake git rsync \
       libsndfile1-dev libfftw3-dev libcairo2-dev libx11-dev lv2-dev"
fi

# ------------------------------------------------- restore/update a repo in place
# Works whether the folder is empty, holds only your own scripts, or is a checkout.
restore_repo() {
  local dir="$1" url="$2"
  local target="$GITROOT/$dir"
  say "Preparing $dir"
  run "mkdir -p '$target'"
  if [ "$DRYRUN" = 1 ]; then printf '   [dry-run] git setup + fetch in %s\n' "$target"; return; fi
  cd "$target"
  if [ -d .git ]; then
    git remote set-url origin "$url" 2>/dev/null || git remote add origin "$url"
  else
    git init -q
    git remote add origin "$url"
  fi
  git fetch -q origin
  local branch
  branch="$(git remote show origin | sed -n 's/.*HEAD branch: //p')"
  [ -n "$branch" ] || die "Could not determine default branch for $dir"
  git checkout -f "$branch"
  git submodule update --init --recursive --jobs "$JOBS"
  echo "    at $(git log --oneline -1)"
}

# -------------------------------------------------------------------- the builds
build_nam() {
  restore_repo "neural-amp-modeler-lv2" "https://github.com/mikeoliphant/neural-amp-modeler-lv2"
  local src="$GITROOT/neural-amp-modeler-lv2"
  say "Building NAM LV2 (cmake, Release, -mcpu=cortex-a76, WAVENET_FRAMES=$FRAMES, $JOBS jobs)"
  run "rm -rf '$src/build' && mkdir -p '$src/build'"
  run "cd '$src/build' && cmake .. \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_CXX_FLAGS='-mcpu=cortex-a76' \
        -DBUILD_INTERNAL_STATIC_WAVENET=ON \
        -DBUILD_STATIC_INTERNAL_NAMA2=ON \
        -DBUILD_INTERNAL_STATIC_LSTM=ON \
        -DBUILD_NAMCORE=ON \
        -DWAVENET_FRAMES=$FRAMES \
        -DMULTIFRAME_8X8_CONVOLUTION=0 \
        -DDISABLE_DENORMALS=ON \
        -DSMART_BYPASS_ENABLED=ON"
  run "cd '$src/build' && make -j$JOBS"
  BUNDLE="$src/build/neural_amp_modeler.lv2"
}

# brummer10 makefiles set .NOTPARALLEL and force -j1 internally: JOBS is ignored here.
build_brummer() {
  local dir="$1" url="$2" bundle="$3"
  restore_repo "$dir" "$url"
  say "Building $dir (single-job by design - the makefile forces it)"
  run "cd '$GITROOT/$dir' && make lv2"
  BUNDLE="$GITROOT/$dir/bin/$bundle"
}

build_neuralrack()  { build_brummer "NeuralRack"       "https://github.com/brummer10/NeuralRack"       "Neuralrack.lv2"; }
build_ratatouille() { build_brummer "Ratatouille.lv2"  "https://github.com/brummer10/Ratatouille.lv2"  "Ratatouille.lv2"; }

# ------------------------------------------------------------------- install/ship
install_local() {
  local bundle="$1" name
  name="$(basename "$bundle")"
  say "Installing $name into ~/.lv2"
  run "mkdir -p '$HOME/.lv2' && rm -rf '$HOME/.lv2/$name' && cp -r '$bundle' '$HOME/.lv2/'"
}

deploy() {
  local bundle="$1" name
  name="$(basename "$bundle")"
  IFS=',' read -ra hosts <<< "$DEPLOY"
  for h in "${hosts[@]}"; do
    local target
    case "$h" in
      pistomp)  target="$PISTOMP_TARGET" ;;
      zynthian) target="$ZYNTHIAN_TARGET" ;;
      pipedal)  target="$PIPEDAL_TARGET" ;;
      "" ) continue ;;
      *) warn "Unknown deploy target '$h' - skipped"; continue ;;
    esac
    say "Sending $name to $target"
    run "scp -r '$bundle' '$target'"
  done
}

finish() {
  local bundle="$1"
  [ "$DRYRUN" = 1 ] || [ -d "$bundle" ] || die "Build finished but $bundle is missing"
  [ "$DRYRUN" = 1 ] || ls -la "$bundle"
  [ "$LOCAL" = 1 ] && install_local "$bundle"
  [ -n "$DEPLOY" ] && deploy "$bundle"
  return 0
}

case "$WHAT" in
  nam)         build_nam;         finish "$BUNDLE" ;;
  neuralrack)  build_neuralrack;  finish "$BUNDLE" ;;
  ratatouille) build_ratatouille; finish "$BUNDLE" ;;
  all)
    build_nam;         finish "$BUNDLE"
    build_neuralrack;  finish "$BUNDLE"
    build_ratatouille; finish "$BUNDLE"
    ;;
esac

say "Done"
cat <<'TIP'
Check what the host sees:
    lv2ls | grep -iE "neural|ratatouille"
Open a GUI over VNC (NeuralRack / Ratatouille have a native X11 GUI; NAM has none):
    jalv Ratatouille
TIP
