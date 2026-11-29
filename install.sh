#!/usr/bin/env bash
# Install the skills into a skills folder (default ~/.claude/skills).
#   ./install.sh                    copy to ~/.claude/skills
#   ./install.sh --link             symlink, so a git pull updates them
#   ./install.sh --force            replace existing installed directories
#   ./install.sh --uninstall        remove installed skills from target directory
#   ./install.sh --target claude|agents  install to ~/.claude/skills (default) or ~/.agents/skills
#   ./install.sh --dir PATH         another skills folder (overrides --target)
set -euo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/skills"
TARGET="claude"; DIR_OVERRIDE=""; LINK=0; FORCE=0; UNINSTALL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --link) LINK=1 ;;
    --force) FORCE=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --target) [ $# -ge 2 ] || { echo "--target requires claude or agents" >&2; exit 2; }; TARGET="$2"; shift ;;
    --dir) [ $# -ge 2 ] || { echo "--dir requires a path" >&2; exit 2; }; DIR_OVERRIDE="$2"; shift ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac; shift
done

if [ -n "$DIR_OVERRIDE" ]; then
  DEST="$DIR_OVERRIDE"
else
  case "$TARGET" in
    claude) DEST="$HOME/.claude/skills" ;;
    agents) DEST="$HOME/.agents/skills" ;;
    *) echo "unknown --target: $TARGET (expected claude or agents)" >&2; exit 2 ;;
  esac
fi

SKILLS=(orchestra council advisor chatgpt-lane kimi-lane deepseek-lane cloud-lane otomode)

if [ $UNINSTALL -eq 1 ]; then
  for s in "${SKILLS[@]}"; do
    if [ -L "$DEST/$s" ]; then
      rm -f "$DEST/$s"
      echo "removed $s from $DEST/$s"
    elif [ -e "$DEST/$s" ]; then
      rm -rf "$DEST/$s"
      echo "removed $s from $DEST/$s"
    else
      echo "not installed: $s"
    fi
  done
  exit 0
fi

mkdir -p "$DEST"
for s in "${SKILLS[@]}"; do
  if [ -L "$DEST/$s" ]; then
    rm -f "$DEST/$s"
  elif [ -e "$DEST/$s" ]; then
    if [ $FORCE -eq 1 ]; then
      rm -rf "$DEST/$s"
    else
      echo "skip $s: $DEST/$s already exists (use --force to replace)"; continue
    fi
  fi
  if [ $LINK -eq 1 ]; then ln -s "$SRC/$s" "$DEST/$s"; else cp -R "$SRC/$s" "$DEST/$s"; fi
  echo "installed $s -> $DEST/$s"
done
case "${OSTYPE:-}" in
  msys*|cygwin*)
    if [ $LINK -eq 1 ] && [ ! -L "$DEST/orchestra" ]; then
      echo "note: Git Bash created a copy instead of a symlink (set MSYS=winsymlinks:nativestrict with Developer Mode for real symlinks, or re-run ./install.sh --force after git pull)."
    fi
    ;;
esac
# The lane skills call the runner as ../orchestra/scripts/..., so all skills must sit side by side.
chmod +x "$DEST/orchestra/scripts/"mmo-* 2>/dev/null || true
"$DEST/orchestra/scripts/mmo-preflight" || true
echo "otomode: run 'python $DEST/otomode/scripts/otomode.py install' once to register its hook (uninstall removes it)."
