#!/usr/bin/env bash
# Restore a git checkout into an existing ~/git folder without touching the
# files already in it (your build_*.sh / send_*.sh scripts stay put).
#
# Usage:
#   ./restore-repo.sh <folder> <git-url>
#   ./restore-repo.sh Ratatouille.lv2 https://github.com/brummer10/Ratatouille.lv2
#   ./restore-repo.sh NeuralRack     https://github.com/brummer10/NeuralRack
set -euo pipefail

DIR="${1:?usage: restore-repo.sh <folder> <git-url>}"
URL="${2:?usage: restore-repo.sh <folder> <git-url>}"
GITROOT="${GITROOT:-$HOME/git}"
JOBS="${JOBS:-4}"

TARGET="$GITROOT/$DIR"
mkdir -p "$TARGET"
cd "$TARGET"

say() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }

if [ -d .git ]; then
  say "$DIR already has a checkout - updating instead"
  git remote set-url origin "$URL"
else
  say "Initialising $DIR from $URL (existing files kept)"
  git init -q
  git remote add origin "$URL"
fi

say "Fetching"
git fetch -q origin

BRANCH="$(git remote show origin | sed -n 's/.*HEAD branch: //p')"
[ -n "$BRANCH" ] || { echo "Could not determine default branch" >&2; exit 1; }

say "Checking out $BRANCH"
git checkout -f "$BRANCH"

say "Submodules"
git submodule update --init --recursive --jobs "$JOBS"

say "Done - $DIR is at $(git log --oneline -1)"
ls -la
