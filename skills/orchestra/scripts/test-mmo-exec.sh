#!/usr/bin/env bash
# Offline test for mmo-exec: fake CLI on PATH, tiny git repo, no model calls.
# Run: bash skills/orchestra/scripts/test-mmo-exec.sh
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

export MMO_KEYS_FILE="$T/no-such-keys.env"

mkdir -p "$T/bin" "$T/out"
cat > "$T/bin/grok" <<'EOF'
#!/bin/sh
case "${FAKE_MODE:-fix}" in
  fix)
    printf 'echo $(( $1 + $2 ))\n' > calc.sh
    echo '{"text": "DONE"}'
    ;;
  broken)
    printf 'echo broken\n' > calc.sh
    echo '{"text": "DONE"}'
    ;;
  stray)
    printf 'echo $(( $1 + $2 ))\n' > calc.sh
    echo stray > stray.txt
    echo '{"text": "DONE"}'
    ;;
  commit-stray)
    printf 'echo $(( $1 + $2 ))\n' > calc.sh
    echo stray > stray.txt
    git add calc.sh stray.txt
    git -c user.email=lane@example.com -c user.name=lane commit -qm "lane committed"
    echo '{"text": "DONE"}'
    ;;
  commit-test-edit)
    printf 'echo $(( $1 + $2 ))\n' > calc.sh
    printf '[ "$(sh calc.sh 0 0)" = 0 ]\n' > calc_test.sh
    git add calc.sh calc_test.sh
    git -c user.email=lane@example.com -c user.name=lane commit -qm "lane tweaked test"
    echo '{"text": "DONE"}'
    ;;
  limit)
    echo '429 rate limit exceeded' >&2
    exit 1
    ;;
esac
EOF
chmod +x "$T/bin/grok"

git init -q "$T/repo"
git -C "$T/repo" config user.email t@example.com
git -C "$T/repo" config user.name t
git -C "$T/repo" config core.autocrlf false
printf 'echo $(( $1 - $2 ))\n' > "$T/repo/calc.sh"
printf '[ "$(sh calc.sh 2 3)" = 5 ]\n' > "$T/repo/calc_test.sh"
git -C "$T/repo" add calc.sh calc_test.sh
git -C "$T/repo" commit -qm init
git -C "$T/repo" checkout -q -b feat/base
echo "feature" > "$T/repo/feature.txt"
git -C "$T/repo" add feature.txt
git -C "$T/repo" commit -qm "feature base"

echo "Fix calc.sh to add." > "$T/brief.md"

run_exec() {
  PATH="$T/bin:$PATH" bash "$HERE/mmo-exec" "$@" > "$T/stdout" 2> "$T/stderr"
}

# 1. Happy path: creates worktree from current branch, runs lane, runs mmo-check --base, exits 0
FAKE_MODE=fix run_exec grok --repo "$T/repo" --brief "$T/brief.md" --cmd "sh calc_test.sh" --task t-ok --out-dir "$T/out" --allow "calc.sh"
rc=$?
if [ $rc -eq 0 ] \
  && grep -q "^<!-- mmo-exec task=t-ok provider=grok run_status=ok check_status=pass check_exit=0 " "$T/stdout" \
  && grep -q "branch=lane/t-ok" "$T/stdout" \
  && grep -q "out=$T/out/t-ok.out.md" "$T/stdout" \
  && grep -q "check=$T/out/t-ok.check.md" "$T/stdout" \
  && [ -d "$T/wt-grok-t-ok" ] \
  && [ -f "$T/wt-grok-t-ok/feature.txt" ] \
  && [ -s "$T/out/t-ok.out.md" ] \
  && [ -s "$T/out/t-ok.check.md" ]; then
  ok "happy path creates worktree from current branch and passes"
else
  bad "happy path: rc=$rc stdout=$(cat "$T/stdout") stderr=$(cat "$T/stderr")"
fi

# 2. Check failure: lane edits broken code -> exit 1 and check_status=fail
FAKE_MODE=broken run_exec grok --repo "$T/repo" --brief "$T/brief.md" --cmd "sh calc_test.sh" --task t-fail --out-dir "$T/out"
rc=$?
if [ $rc -eq 1 ] && grep -q "run_status=ok check_status=fail check_exit=1 " "$T/stdout"; then
  ok "check failure returns 1 with check_status=fail"
else
  bad "check failure: rc=$rc stdout=$(cat "$T/stdout")"
fi

# 3. Policy violation: lane edits file outside --allow -> exit 3 and check_status=policy
FAKE_MODE=stray run_exec grok --repo "$T/repo" --brief "$T/brief.md" --cmd "sh calc_test.sh" --task t-pol --out-dir "$T/out" --allow "calc.sh"
rc=$?
if [ $rc -eq 3 ] && grep -q "run_status=ok check_status=policy check_exit=3 " "$T/stdout"; then
  ok "policy violation outside --allow returns 3"
else
  bad "policy violation: rc=$rc stdout=$(cat "$T/stdout")"
fi

# 4. Lane failure (limit): skips mmo-check and returns mmo-run's exit code (6)
FAKE_MODE=limit run_exec grok --repo "$T/repo" --brief "$T/brief.md" --cmd "sh calc_test.sh" --task t-limit --out-dir "$T/out"
rc=$?
if [ $rc -eq 6 ] \
  && grep -q "run_status=limit run_exit=6 check_status=skipped " "$T/stdout" \
  && [ ! -e "$T/out/t-limit.check.md" ]; then
  ok "lane failure skips mmo-check and forwards exit code"
else
  bad "lane failure: rc=$rc stdout=$(cat "$T/stdout") stderr=$(cat "$T/stderr")"
fi

# 5. Committed-by-lane still caught because --base is automatically pinned
FAKE_MODE=commit-stray run_exec grok --repo "$T/repo" --brief "$T/brief.md" --cmd "sh calc_test.sh" --task t-commit --out-dir "$T/out" --allow "calc.sh"
rc=$?
if [ $rc -eq 3 ] \
  && grep -q "run_status=ok check_status=policy check_exit=3 " "$T/stdout" \
  && grep -q "stray.txt" "$T/out/t-commit.check.md"; then
  ok "committed stray file still caught via auto-pinned --base"
else
  bad "committed stray: rc=$rc stdout=$(cat "$T/stdout")"
fi

# 6. Committed test edit still caught with --strict-tests
FAKE_MODE=commit-test-edit run_exec grok --repo "$T/repo" --brief "$T/brief.md" --cmd "sh calc_test.sh" --task t-strict --out-dir "$T/out" --strict-tests
rc=$?
if [ $rc -eq 3 ] && grep -q "check_status=policy" "$T/stdout" && grep -q "STRICT TESTS" "$T/out/t-strict.check.md"; then
  ok "committed test edit caught by --strict-tests"
else
  bad "committed test edit: rc=$rc stdout=$(cat "$T/stdout")"
fi

# 7. Pre-existing stale worktree fails with exit 9
git -C "$T/repo" worktree add -q "$T/wt-stale" -b lane/t-stale
echo "moved" > "$T/repo/moved.txt"
git -C "$T/repo" add moved.txt
git -C "$T/repo" commit -qm "repo moved on"
FAKE_MODE=fix run_exec grok --repo "$T/repo" --worktree "$T/wt-stale" --brief "$T/brief.md" --cmd "sh calc_test.sh" --task t-stale --out-dir "$T/out"
rc=$?
if [ $rc -eq 9 ] && grep -q "run_status=base run_exit=9 check_status=skipped " "$T/stdout"; then
  ok "pre-existing stale worktree refused with exit 9"
else
  bad "stale worktree: rc=$rc stdout=$(cat "$T/stdout") stderr=$(cat "$T/stderr")"
fi

exit $fail
