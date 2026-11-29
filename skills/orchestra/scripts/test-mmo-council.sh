#!/usr/bin/env bash
# Offline test for mmo-council: fake providers and fake CLIs on PATH, no model calls.
# Run: bash skills/orchestra/scripts/test-mmo-council.sh
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PY="$(command -v python3 || command -v python)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; [ -f "$T/stderr" ] && sed 's/^/    err: /' "$T/stderr"; fail=1; }

mkdir -p "$T/scripts/providers" "$T/bin" "$T/work"
cp "$HERE/mmo-council" "$HERE/mmo-run" "$T/scripts/"
for f in "$HERE"/mmo_*.py; do [ -f "$f" ] && cp "$f" "$T/scripts/"; done

prov() { # lane, default_model
  cat > "$T/scripts/providers/$1.sh" <<P
LANE_BIN=$1
LANE_DEFAULT_MODEL="$2"
LANE_FAMILY=any
LANE_RO=sandbox
LANE_EXTRACT=text
LANE_VERIFIED=docs-test
lane_cmd() { CMD=("\$LANE_BIN"); [ -n "\$MODEL" ] && CMD+=(--model "\$MODEL"); CMD+=("\$PROMPT"); }
P
}

# Fake CLIs log their args to $T/args-<bin> and echo a distinct answer (or fail when told).
fake() {
  cat > "$T/bin/$1" <<F
#!/bin/sh
printf '%s\n' "\$@" >> "$T/args-$1"
if [ "\${FAIL_${1}:-0}" = "1" ]; then
  echo "error: ${1} failed" >&2
  exit 1
fi
echo "Answer from $1"
F
  chmod +x "$T/bin/$1"
}

for p in codex kimi deepseek fakeprov p1 p2 p3 p4 p5 p6 p7 p8 p9; do
  prov "$p" "${p}-default"
  fake "$p"
done

echo "Which cache eviction policy should we use?" > "$T/q.md"
council() { PATH="$T/bin:$PATH" bash "$T/scripts/mmo-council" "$@" > "$T/stdout" 2> "$T/stderr"; }

# 1. Default panel + anonymization + order-reversed.txt + JSONL MMO_LOG
L="$T/council.jsonl"
MMO_LOG="$L" MMO_TASK="cache-policy" council --question "$T/q.md" --outdir "$T/out-default" -C "$T/work" -t 10
rc=$?
[ $rc -eq 0 ] && [ -s "$T/out-default/answer-A.md" ] && [ -s "$T/out-default/answer-B.md" ] && [ -s "$T/out-default/answer-C.md" ] \
  && ok "default panel produces 3 answers" || bad "default panel"
grep -q "codex:gpt-6-astra" "$T/out-default/key.txt" \
  && grep -q "kimi:kimi-code/k3.1-pro" "$T/out-default/key.txt" \
  && grep -q "deepseek:deepseek/deepseek-v4-pro" "$T/out-default/key.txt" \
  && ok "key.txt maps all 3 default lanes" || bad "key.txt default lanes"

# Anonymized answers must not contain mmo header or model/provider names from key
if ! grep -q "<!-- mmo" "$T/out-default/answer-A.md" && ! grep -q "gpt-6-astra" "$T/out-default/answer-A.md"; then
  ok "answers are stripped of header and model ids"
else
  bad "answers leak header or model id"
fi

# order-reversed.txt is exact reverse of A, B, C
rev_got="$(tr '\n' ' ' < "$T/out-default/order-reversed.txt")"
[ "$rev_got" = "answer-C.md answer-B.md answer-A.md " ] \
  && ok "order-reversed.txt reverses answer order" || bad "order-reversed.txt ($rev_got)"

"$PY" - "$L" <<'PY' && ok "MMO_LOG JSONL records council entry" || bad "MMO_LOG council entry"
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    rows = [json.loads(line) for line in f if line.strip()]
councils = [r for r in rows if r.get("kind") == "council"]
assert len(councils) == 1
assert councils[0]["lanes"] == 3 and councils[0]["answered"] == 3
assert councils[0]["task"] == "cache-policy"
PY

# 2. --lane provider without :model uses default model and does NOT pass -m to mmo-run
rm -f "$T/args-fakeprov"
MMO_RUN_WRAP="$T/wrap-run.sh"
cat > "$MMO_RUN_WRAP" <<W
#!/usr/bin/env bash
printf '%s\n' "\$@" >> "$T/mmo-run-args"
exec "$T/scripts/mmo-run" "\$@"
W
chmod +x "$MMO_RUN_WRAP"
MMO_RUN="$MMO_RUN_WRAP" council --question "$T/q.md" --outdir "$T/out-nomodel" -C "$T/work" -t 10 --lane fakeprov
rc=$?
[ $rc -eq 0 ] && [ -s "$T/out-nomodel/answer-A.md" ] && ! grep -qx -- "-m" "$T/mmo-run-args" \
  && grep -q "fakeprov-default" "$T/args-fakeprov" \
  && ok "--lane without :model omits -m and uses default model" || bad "--lane without :model"

# 3. 9+ lanes without set -u crash
council --question "$T/q.md" --outdir "$T/out-nine" -C "$T/work" -t 10 \
  --lane p1:m1 --lane p2:m2 --lane p3:m3 --lane p4:m4 --lane p5:m5 \
  --lane p6:m6 --lane p7:m7 --lane p8:m8 --lane p9:m9
rc=$?
[ $rc -eq 0 ] && [ "$(wc -l < "$T/out-nine/key.txt" | tr -d ' ')" = "9" ] \
  && [ -s "$T/out-nine/answer-I.md" ] && [ "$(wc -l < "$T/out-nine/order-reversed.txt" | tr -d ' ')" = "9" ] \
  && ok "9+ lanes handled without unbound variable crash" || bad "9+ lanes"

# 4. --roster picks up to 3 READY lanes from distinct families (strong > middle > opinion > cheap; skips subagent)
cat > "$T/roster.json" <<'JSON'
{
  "version": 1,
  "lanes": [
    {"lane": "subagent", "model": "opus", "family": "anthropic", "tier": "strong", "kind": "subagent", "ready": true},
    {"lane": "p1", "model": "not-ready", "family": "openai", "tier": "strong", "kind": "external", "ready": false},
    {"lane": "p2", "model": "m-strong-oa", "family": "openai", "tier": "strong", "kind": "external", "ready": true},
    {"lane": "p3", "model": "m-mid-oa", "family": "openai", "tier": "middle", "kind": "external", "ready": true},
    {"lane": "p4", "model": "m-mid-gg", "family": "google", "tier": "middle", "kind": "external", "ready": true},
    {"lane": "p5", "model": "m-bulk-xa", "family": "xai", "tier": "bulk", "kind": "external", "ready": true},
    {"lane": "p6", "model": "m-cheap-ds", "family": "deepseek", "tier": "cheap", "kind": "external", "ready": true},
    {"lane": "p7", "model": "m-op-ms", "family": "moonshot", "tier": "opinion", "kind": "external", "ready": true}
  ]
}
JSON
council --question "$T/q.md" --outdir "$T/out-roster" -C "$T/work" -t 10 --roster "$T/roster.json"
rc=$?
[ $rc -eq 0 ] \
  && grep -q "p2:m-strong-oa" "$T/out-roster/key.txt" \
  && grep -q "p4:m-mid-gg" "$T/out-roster/key.txt" \
  && grep -q "p7:m-op-ms" "$T/out-roster/key.txt" \
  && ! grep -q "subagent" "$T/out-roster/key.txt" \
  && ! grep -q "p3:m-mid-oa" "$T/out-roster/key.txt" \
  && ok "--roster picks 3 distinct families in tier priority order (skipping subagent)" || bad "--roster selection"

# 5. --min-answers: 2 of 3 exits 0; 1 of 3 exits 3 with clear message; 0 of 3 exits 3
FAIL_p3=1 council --question "$T/q.md" --outdir "$T/out-two" -C "$T/work" -t 10 --lane p1:m1 --lane p2:m2 --lane p3:m3
[ $? -eq 0 ] && grep -q "FAILED" "$T/out-two/status.txt" && ok "2 of 3 answering exits 0" || bad "2 of 3 answering"

FAIL_p2=1 FAIL_p3=1 council --question "$T/q.md" --outdir "$T/out-one" -C "$T/work" -t 10 --lane p1:m1 --lane p2:m2 --lane p3:m3
rc=$?
[ $rc -eq 3 ] \
  && grep -q "fewer than 2 panelists answered; not a valid council" "$T/out-one/status.txt" \
  && grep -q "fewer than 2 panelists answered; not a valid council" "$T/stderr" \
  && ok "1 of 3 answering exits 3 with clear warning" || bad "1 of 3 answering (rc=$rc)"

FAIL_p1=1 FAIL_p2=1 FAIL_p3=1 council --question "$T/q.md" --outdir "$T/out-zero" -C "$T/work" -t 10 --lane p1:m1 --lane p2:m2 --lane p3:m3
[ $? -eq 3 ] && ok "0 of 3 answering exits 3" || bad "0 of 3 answering"

# 6. --roster with no FILE defaults to .mmo/roster.json, and --min-answers 1 overrides default 2
mkdir -p "$T/roster-cwd/.mmo"
cp "$T/roster.json" "$T/roster-cwd/.mmo/roster.json"
(cd "$T/roster-cwd" && FAIL_p4=1 FAIL_p7=1 council --question "$T/q.md" --outdir "$T/out-roster-def" -C "$T/work" -t 10 --roster --min-answers 1)
[ $? -eq 0 ] && grep -q "p2:m-strong-oa" "$T/out-roster-def/key.txt" \
  && ok "--roster defaults to .mmo/roster.json and --min-answers 1 allows 1 answer" || bad "--roster default + --min-answers 1"

# 7. MMO_TASK with quotes and backslashes produces valid JSONL via json.dumps
cat > "$T/stub-run.sh" <<'S'
#!/usr/bin/env bash
out=""
while [ $# -gt 0 ]; do
  case "$1" in
    --out) out="$2"; shift 2 ;;
    *) shift ;;
  esac
done
mkdir -p "$(dirname "$out")"
printf '<!-- mmo status=ok -->\nstub answer\n' > "$out"
S
chmod +x "$T/stub-run.sh"
L_ESC="$T/escaped.jsonl"
MMO_RUN="$T/stub-run.sh" MMO_LOG="$L_ESC" MMO_TASK='fix "auth" \ path' \
  council --question "$T/q.md" --outdir "$T/out-esc" -C "$T/work" -t 10 --lane p1:m1 --lane p2:m2
"$PY" - "$L_ESC" <<'PY' && ok "MMO_TASK with quotes/backslashes produces valid JSONL" || bad "MMO_TASK escaping"
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    rows = [json.loads(line) for line in f if line.strip()]
assert len(rows) == 1
assert rows[0]["kind"] == "council"
assert rows[0]["task"] == 'fix "auth" \\ path', repr(rows[0]["task"])
PY

[ $fail -eq 0 ] && echo "all mmo-council tests passed" || { echo "some mmo-council tests FAILED"; exit 1; }
