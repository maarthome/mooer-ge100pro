#!/usr/bin/env bash
#
# move-forks.sh - move your own GitHub repos (origin = github.com/<user>/...)
# from ~/git into ~/git/<user>/, then fix absolute paths in your helper scripts.
#
# Dry-run by default. Nothing changes until you pass --go.
#
# Usage:
#   ./move-forks.sh                 # show what would happen
#   ./move-forks.sh --go            # actually move
#   USER_NAME=maarthome ./move-forks.sh --go
#
# Env:
#   GITROOT=~/git        where the repos live now
#   USER_NAME=maarthome  your GitHub account name (also the destination folder)
#
set -euo pipefail

GITROOT="${GITROOT:-$HOME/git}"
USER_NAME="${USER_NAME:-maarthome}"
DEST="$GITROOT/$USER_NAME"
GO=0
[ "${1:-}" = "--go" ] && GO=1

say()  { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m(!) %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }

[ -d "$GITROOT" ] || { echo "No such directory: $GITROOT" >&2; exit 1; }
[ "$GO" = 1 ] || warn "DRY RUN - nothing will be changed. Re-run with --go to apply."

# ------------------------------------------------- find repos whose origin is yours
say "Scanning $GITROOT"
MINE=()
OTHER=()
NOREPO=()
for d in "$GITROOT"/*/; do
  name="$(basename "$d")"
  [ "$name" = "$USER_NAME" ] && continue
  if [ ! -d "$d/.git" ]; then
    NOREPO+=("$name")
    continue
  fi
  url="$(git -C "$d" remote get-url origin 2>/dev/null || echo '')"
  case "$url" in
    *github.com[:/]"$USER_NAME"/*) MINE+=("$name") ;;
    *) OTHER+=("$name|$url") ;;
  esac
done

printf '\n  Yours (origin = %s), will move: %s\n' "$USER_NAME" "${#MINE[@]}"
for m in ${MINE+"${MINE[@]}"}; do info "$m"; done

printf '\n  Not yours, left alone: %s\n' "${#OTHER[@]}"
for o in ${OTHER+"${OTHER[@]}"}; do info "${o%%|*}  <- ${o#*|}"; done

printf '\n  No checkout (only loose files), left alone: %s\n' "${#NOREPO[@]}"
for n in ${NOREPO+"${NOREPO[@]}"}; do info "$n"; done

[ "${#MINE[@]}" -gt 0 ] || { say "Nothing to move"; exit 0; }

# ------------------------------------------------------------------------- move
say "Moving into $DEST"
if [ "$GO" = 1 ]; then
  mkdir -p "$DEST"
else
  info "[dry-run] mkdir -p $DEST"
fi

for m in "${MINE[@]}"; do
  if [ -e "$DEST/$m" ]; then
    warn "$DEST/$m already exists - skipping $m"
    continue
  fi
  if [ "$GO" = 1 ]; then
    mv "$GITROOT/$m" "$DEST/$m"
    info "moved $m"
  else
    info "[dry-run] mv $GITROOT/$m $DEST/$m"
  fi
done

# ------------------------------------------- fix absolute paths in helper scripts
# Rewrites <gitroot>/<repo> -> <gitroot>/<user>/<repo> inside *.sh, keeping a .bak.
say "Fixing absolute paths in *.sh"
for m in "${MINE[@]}"; do
  target="$DEST/$m"
  [ -d "$target" ] || target="$GITROOT/$m"   # dry-run: still in the old place
  while IFS= read -r -d '' f; do
    if grep -q "$GITROOT/$m" "$f" 2>/dev/null; then
      if [ "$GO" = 1 ]; then
        sed -i.bak "s|$GITROOT/$m|$DEST/$m|g" "$f"
        info "patched $f  (backup: $(basename "$f").bak)"
      else
        info "[dry-run] would patch $f"
        grep -n "$GITROOT/$m" "$f" | head -3 | sed 's/^/        /'
      fi
    fi
  done < <(find "$target" -maxdepth 2 -name '*.sh' -print0 2>/dev/null)
done

# ------------------------------------------------------- report stale build dirs
say "Stale build directories (absolute paths baked in - must be reconfigured)"
FOUND=0
for m in "${MINE[@]}"; do
  target="$DEST/$m"; [ -d "$target" ] || target="$GITROOT/$m"
  while IFS= read -r -d '' c; do
    info "$(dirname "$c")"
    FOUND=1
  done < <(find "$target" -maxdepth 3 -name CMakeCache.txt -print0 2>/dev/null)
done
[ "$FOUND" = 1 ] || info "none found"
if [ "$FOUND" = 1 ]; then
  warn "Delete those build folders yourself and re-run cmake - this script will not remove them."
fi

say "Scan for other references you may need to fix by hand"
info "grep -rl '$GITROOT/' ~ --include='*.sh' --include='*.service' --include='*.desktop' 2>/dev/null | grep -v '$DEST'"

say "Done"
[ "$GO" = 1 ] || warn "That was a dry run. Re-run with --go to apply."
