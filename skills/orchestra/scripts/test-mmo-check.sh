#!/usr/bin/env bash
# Offline test for mmo-check: a tiny git repo, no model calls.
# Run: bash skills/orchestra/scripts/test-mmo-check.sh
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0
expect() { # name, wanted exit code, wanted text in the report, then the mmo-check arguments
  local name="$1" want="$2" text="$3"; shift 3
  bash "$HERE/mmo-check" "$@" --out "$T/report" 2>/dev/null; local rc=$?
  if [ $rc -eq "$want" ] && grep -q -- "$text" "$T/report"; then echo "PASS $name"
  else echo "FAIL $name: exit $rc (wanted $want), report:"; sed 's/^/    /' "$T/report"; fail=1; fi
}

git init -q "$T/main"
cd "$T/main" || exit 1
git config user.email t@example.com; git config user.name t; git config core.autocrlf false
printf 'echo $(( $1 - $2 ))\n' > calc.sh                       # the bug: subtracts
printf '[ "$(sh calc.sh 0 0)" = 0 ]\n' > calc_test.sh
git add . && git commit -qm init
fresh() { git worktree remove --force "$T/wt" 2>/dev/null; git branch -qD lane/x 2>/dev/null; git worktree add -q "$T/wt" -b lane/x; }

fresh   # a real fix with a test that fails without it
printf 'echo $(( $1 + $2 ))\n' > "$T/wt/calc.sh"
printf '[ "$(sh calc.sh 0 0)" = 0 ] && [ "$(sh calc.sh 2 3)" = 5 ]\n' > "$T/wt/calc_test.sh"
expect "fix with a failing-before test passes" 0 "status=pass" -C "$T/wt" --cmd "sh calc_test.sh" --red
expect "changed existing test is listed" 0 "M calc_test.sh" -C "$T/wt" --cmd "sh calc_test.sh"
expect "protected test file touched" 3 "PROTECTED" -C "$T/wt" --cmd "sh calc_test.sh" --protect "*_test.sh"
echo x > "$T/wt/stray.txt"
expect "file outside the allowed list" 3 "stray.txt" -C "$T/wt" --cmd "sh calc_test.sh" --allow "calc*.sh"

fresh   # the check passes without the change: it proves nothing
printf '# tidy\necho $(( $1 - $2 ))\n' > "$T/wt/calc.sh"
expect "check that passes on the base is not red" 5 "NOT RED" -C "$T/wt" --cmd "sh calc_test.sh" --red

fresh   # a broken change
printf 'echo broken\n' > "$T/wt/calc.sh"
expect "failing check" 1 "status=fail" -C "$T/wt" --cmd "sh calc_test.sh"
expect "timeout" 4 "status=timeout" -C "$T/wt" --cmd "sleep 20" -t 1

printf '{}\n' > "$T/wt/package.json"; printf 'echo $(( $1 - $2 ))\n' > "$T/wt/calc.sh"
expect "dependency manifest reported" 0 "deps_changed=1" -C "$T/wt" --cmd "sh calc_test.sh"

fresh   # deleting an existing test fails policy unless --allow-test-delete is passed
printf '[ "$(sh calc.sh 0 0)" = 0 ]\n' > "$T/wt/calc2_test.sh"
git -C "$T/wt" add calc2_test.sh && git -C "$T/wt" commit -qm add_calc2_test
rm "$T/wt/calc2_test.sh"
expect "deleted existing test fails policy" 3 "status=policy" -C "$T/wt" --cmd "sh calc_test.sh"
expect "deleted existing test allowed with --allow-test-delete" 0 "status=pass" -C "$T/wt" --cmd "sh calc_test.sh" --allow-test-delete
# --red also removes deleted test from base worktree (so base passes -> exit 5 not-red)
printf 'exit 1\n' > "$T/wt/fail_test.sh"
git -C "$T/wt" add fail_test.sh && git -C "$T/wt" commit -qm add_fail_test
rm "$T/wt/fail_test.sh"
expect "--red removes deleted test from base worktree" 5 "NOT RED" -C "$T/wt" --cmd 'for f in *_test.sh; do sh "$f" || exit 1; done' --red --allow-test-delete

fresh   # --strict-tests fails modified existing test with exit 3
printf '[ "$(sh calc.sh 0 0)" = 0 ] && true\n' > "$T/wt/calc_test.sh"
expect "--strict-tests fails modified test" 3 "status=policy" -C "$T/wt" --cmd "sh calc_test.sh" --strict-tests

fresh   # unpinned committed branch without --base warns unpinned_commits=yes
printf 'echo $(( $1 + $2 ))\n' > "$T/wt/calc.sh"
git -C "$T/wt" commit -am "committed fix" -q
expect "unpinned committed branch warns without --base" 0 "unpinned_commits=yes" -C "$T/wt" --cmd "sh calc_test.sh"
if grep -q -- "WARNING: --base was not passed" "$T/report"; then echo "PASS unpinned warning line present"
else echo "FAIL unpinned warning line missing"; fail=1; fi
DEF_BR="$(git -C "$T/main" symbolic-ref --short HEAD)"
expect "passing --base clears unpinned warning" 0 "status=pass" -C "$T/wt" --cmd "sh calc_test.sh" --base "$DEF_BR"
if ! grep -q "unpinned_commits=yes" "$T/report"; then echo "PASS --base clears unpinned_commits"
else echo "FAIL --base still reported unpinned_commits"; fail=1; fi

PY=""
for _p in python3 python; do
  if command -v "$_p" >/dev/null 2>&1 && "$_p" -c 'import sys' >/dev/null 2>&1; then PY="$_p"; break; fi
done
[ -n "$PY" ] || { echo "FAIL python not found"; exit 1; }

fresh   # --red copies conftest.py helper into base worktree
cat > "$T/wt/conftest.py" <<'EOF'
EXPECTED = 5
EOF
cat > "$T/wt/test_calc.py" <<'EOF'
import subprocess, sys
from conftest import EXPECTED
out = subprocess.check_output(["sh", "calc.sh", "2", "3"], text=True).strip()
assert int(out) == EXPECTED, f"got {out}"
EOF
# First: with calc.sh unfixed, --red fails on assertion (pass exit 0)
printf 'echo $(( $1 + $2 ))\n' > "$T/wt/calc.sh"
expect "--red with conftest.py fix passes" 0 "status=pass" -C "$T/wt" --cmd "$PY test_calc.py" --red
# Second: with calc.sh already returning 5 on base (no real fix), conftest.py MUST be copied
# into $TMP/red so test_calc.py runs without ImportError and passes on base -> exit 5 (NOT RED).
printf 'echo 5\n' > "$T/wt/calc.sh"
git -C "$T/wt" commit -am "already returns 5" -q
cat > "$T/wt/conftest.py" <<'EOF'
EXPECTED = 5
EOF
cat > "$T/wt/test_calc.py" <<'EOF'
import subprocess
from conftest import EXPECTED
out = subprocess.check_output(["sh", "calc.sh", "2", "3"], text=True).strip()
assert int(out) == EXPECTED
EOF
expect "--red copies conftest.py so passing base is detected as NOT RED" 5 "NOT RED" -C "$T/wt" --cmd "$PY test_calc.py" --red

fresh   # MMO_TASK with quotes and backslashes writes valid JSONL
MMO_LOG="$T/log.jsonl" MMO_TASK='fix "quoted" \path\to\file' \
  bash "$HERE/mmo-check" -C "$T/wt" --cmd "sh calc_test.sh" --out "$T/report" 2>/dev/null
if "$PY" -c 'import json, sys; d = json.loads(sys.stdin.read().strip()); assert d["task"] == sys.argv[1] and d["kind"] == "check"' 'fix "quoted" \path\to\file' < "$T/log.jsonl"; then
  echo "PASS MMO_LOG valid JSON with quotes and backslashes"
else
  echo "FAIL MMO_LOG invalid JSON:"; cat "$T/log.jsonl"; fail=1
fi

[ "$(git worktree list | wc -l)" -eq 2 ] || { echo "FAIL leftover worktree"; git worktree list; fail=1; }
exit $fail
