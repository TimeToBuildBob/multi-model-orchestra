#!/usr/bin/env bash
# Offline test for mmo-clean: exercises dry-run, --prefix, --apply, --force, and safety guards.
# Run: bash skills/orchestra/scripts/test-mmo-clean.sh
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

git init -q "$T/repo"
git -C "$T/repo" config user.email t@example.com
git -C "$T/repo" config user.name t
git -C "$T/repo" config core.autocrlf false
echo "init" > "$T/repo/README.md"
git -C "$T/repo" add README.md
git -C "$T/repo" commit -qm init

# Create linked worktrees: clean/merged, dirty, unmerged, non-wt prefix, and a non-lane branch
git -C "$T/repo" worktree add -q "$T/wt-clean" -b lane/clean
git -C "$T/repo" worktree add -q "$T/wt-dirty" -b lane/dirty
echo "dirty" > "$T/wt-dirty/scratch.txt"

git -C "$T/repo" worktree add -q "$T/wt-unmerged" -b otomode-1/unmerged
echo "wip" > "$T/wt-unmerged/wip.txt"
git -C "$T/repo/wt-unmerged" add wip.txt 2>/dev/null || git -C "$T/wt-unmerged" add wip.txt
git -C "$T/wt-unmerged" commit -qm "unmerged work"

git -C "$T/repo" worktree add -q "$T/other-wt" -b lane/other
git -C "$T/repo" worktree add -q "$T/wt-feat" -b feat/keep

# Orphaned lane branches (no worktree)
git -C "$T/repo" branch lane/orphan-merged
git -C "$T/repo" checkout -q -b otomode-2/orphan-unmerged
echo "orphan" > "$T/repo/orphan.txt"
git -C "$T/repo" add orphan.txt && git -C "$T/repo" commit -qm "orphan unmerged"
git -C "$T/repo" checkout -q -
rm -f "$T/repo/orphan.txt"

# 1. Dry-run: prints planned actions & skips, removes nothing
out="$(bash "$HERE/mmo-clean" -C "$T/repo" 2>&1)"; rc=$?
if [ $rc -eq 0 ] \
  && printf '%s\n' "$out" | grep -q "DRY-RUN remove worktree:.*wt-clean" \
  && printf '%s\n' "$out" | grep -q "DRY-RUN delete branch: lane/clean" \
  && printf '%s\n' "$out" | grep -q "SKIP (dirty):.*wt-dirty" \
  && printf '%s\n' "$out" | grep -q "SKIP (unmerged):.*wt-unmerged" \
  && printf '%s\n' "$out" | grep -q "DRY-RUN delete branch: lane/orphan-merged" \
  && printf '%s\n' "$out" | grep -q "SKIP (unmerged): branch otomode-2/orphan-unmerged"; then
  ok "dry-run output lists removals and skips"
else
  bad "dry-run output unexpected: $out"
fi
[ -d "$T/wt-clean" ] && [ -d "$T/wt-dirty" ] && [ -d "$T/wt-unmerged" ] && [ -d "$T/other-wt" ] \
  && ok "dry-run leaves all worktrees intact" || bad "dry-run removed a worktree"

# 2. --prefix with --apply removes only matching clean merged worktree + its lane branch
out="$(bash "$HERE/mmo-clean" -C "$T/repo" --prefix "wt-*" --apply 2>&1)"; rc=$?
if [ $rc -eq 0 ] \
  && [ ! -d "$T/wt-clean" ] \
  && ! git -C "$T/repo" show-ref --verify --quiet refs/heads/lane/clean \
  && [ -d "$T/other-wt" ] \
  && git -C "$T/repo" show-ref --verify --quiet refs/heads/lane/other \
  && [ ! -d "$T/wt-feat" ] \
  && git -C "$T/repo" show-ref --verify --quiet refs/heads/feat/keep; then
  ok "--prefix + --apply removes matching worktrees and lane branches only"
else
  bad "--prefix + --apply failed: rc=$rc out=$out"
fi

# 3. --apply without --prefix cleans remaining clean merged worktree & merged orphan, skips dirty/unmerged
out="$(bash "$HERE/mmo-clean" -C "$T/repo" --apply 2>&1)"; rc=$?
if [ $rc -eq 0 ] \
  && [ ! -d "$T/other-wt" ] \
  && ! git -C "$T/repo" show-ref --verify --quiet refs/heads/lane/other \
  && ! git -C "$T/repo" show-ref --verify --quiet refs/heads/lane/orphan-merged \
  && [ -d "$T/wt-dirty" ] \
  && [ -d "$T/wt-unmerged" ] \
  && git -C "$T/repo" show-ref --verify --quiet refs/heads/otomode-2/orphan-unmerged; then
  ok "--apply removes clean merged and skips dirty/unmerged"
else
  bad "--apply behavior unexpected: rc=$rc out=$out"
fi

# 4. --apply --force removes dirty and unmerged worktrees and branches, but never main checkout
out="$(bash "$HERE/mmo-clean" -C "$T/repo" --apply --force 2>&1)"; rc=$?
if [ $rc -eq 0 ] \
  && [ ! -d "$T/wt-dirty" ] \
  && [ ! -d "$T/wt-unmerged" ] \
  && ! git -C "$T/repo" show-ref --verify --quiet refs/heads/lane/dirty \
  && ! git -C "$T/repo" show-ref --verify --quiet refs/heads/otomode-1/unmerged \
  && ! git -C "$T/repo" show-ref --verify --quiet refs/heads/otomode-2/orphan-unmerged \
  && [ -d "$T/repo/.git" ] \
  && [ "$(git -C "$T/repo" worktree list | wc -l)" -eq 1 ]; then
  ok "--apply --force cleans dirty/unmerged and preserves main checkout"
else
  bad "--apply --force failed: rc=$rc out=$out"
fi

# 5. Invoking -C from a linked worktree still preserves main checkout
git -C "$T/repo" worktree add -q "$T/wt-self" -b lane/self
out="$(bash "$HERE/mmo-clean" -C "$T/wt-self" --apply 2>&1)"; rc=$?
if [ $rc -eq 0 ] \
  && [ ! -d "$T/wt-self" ] \
  && ! git -C "$T/repo" show-ref --verify --quiet refs/heads/lane/self \
  && [ -d "$T/repo/.git" ]; then
  ok "-C on linked worktree removes linked worktree and preserves main"
else
  bad "-C on linked worktree failed: rc=$rc out=$out"
fi

exit $fail
