#!/usr/bin/env bash
# Offline test for mmo_classify.py: no model calls. Run: bash skills/orchestra/scripts/test-mmo-classify.sh
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PY="$(command -v python3 || command -v python)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0
check() { # name expected provider prompt-file err-file
  got="$("$PY" "$HERE/mmo_classify.py" "$3" "$4" "$5" /dev/null)"
  if [ "$got" = "$2" ]; then echo "PASS $1 -> $got"; else echo "FAIL $1: expected $2, got $got"; fail=1; fi
}
printf 'Review this design.\nNote: the API returns 429 rate limit and quota errors.\nPlease answer briefly.\n' > "$T/brief"
MNF='ERROR: {"error":{"message":"The '"'"'gpt-x'"'"' model is not supported when using Codex with a ChatGPT account.","code":"model_not_found"}} 400 Bad Request'

{ echo "user"; cat "$T/brief"; echo "$MNF"; } > "$T/e1"
check "echoed 429 brief + model_not_found" model codex "$T/brief" "$T/e1"

printf 'ERROR: exceeded retry limit, last status: 429 Too Many Requests (rate limit)\n' > "$T/e2"
check "real rate limit" limit codex "$T/brief" "$T/e2"

{ cat "$T/brief"; echo "ERROR: 401 Unauthorized, please sign in again"; } > "$T/e3"
check "auth error" auth codex "$T/brief" "$T/e3"

{ echo "user"; cat "$T/brief"; echo "ERROR: connection reset"; } > "$T/e4"
check "echoed brief only, plain failure" failed codex "$T/brief" "$T/e4"

printf 'LLM provider error: 402 insufficient balance\n' > "$T/e5"
check "kimi/deepseek empty balance" limit deepseek "$T/brief" "$T/e5"

printf 'unknown model: deepseek/nope\n' > "$T/e6"
check "unknown model (kimi)" model kimi "$T/brief" "$T/e6"
printf 'error: invalid model selection (--model "x"): model x is not recognized as a known model or custom model in settings
' > "$T/e6b"
check "unknown model (agy)" model agy "$T/brief" "$T/e6b"

printf 'qwen lane error: No auth type is selected. Please configure an auth type (e.g. via settings or --auth-type)
' > "$T/e7"
check "qwen signed out (real text)" auth qwen "$T/brief" "$T/e7"

printf 'Execution failed: Model "no-such-model-xyz" is not available.
' > "$T/e8"
check "copilot unknown model (real text)" model copilot "$T/brief" "$T/e8"

printf 'Upstream request failed: Model is unavailable
' > "$T/e9"
check "opencode model is unavailable" model opencode "$T/brief" "$T/e9"

printf 'Your credit balance is too low to access the Anthropic API.
' > "$T/e10"
check "anthropic credit balance too low" limit claude "$T/brief" "$T/e10"

printf 'Error: RESOURCE_EXHAUSTED: Resource has been exhausted
' > "$T/e11"
check "gemini resource exhausted" limit gemini "$T/brief" "$T/e11"

printf 'Error: invalid_api_key provided for provider
' > "$T/e12"
check "invalid_api_key auth error" auth codex "$T/brief" "$T/e12"

printf 'API Error: 529 {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}
' > "$T/e12a"
check "anthropic overloaded_error" limit claude "$T/brief" "$T/e12a"
printf 'Traceback: failed at build.py line 529
' > "$T/e12b"
check "a lone 529 is not a limit" failed claude "$T/brief" "$T/e12b"

# A looser key phrase must not win over a message that is really about the model or the quota.
printf 'HTTP 404 x: The model foo does not exist or your API key is missing access
' > "$T/e13"
check "model error that also mentions the key" model api "$T/brief" "$T/e13"
printf 'HTTP 429 x: Rate limit exceeded; API key is invalid for higher tier
' > "$T/e14"
check "rate limit that also mentions the key" limit api "$T/brief" "$T/e14"
printf 'Error: the API key is expired
' > "$T/e15"
check "expired key alone is auth" auth grok "$T/brief" "$T/e15"

# End to end with a fake codex on PATH: brief mentions 429, CLI fails with model_not_found / succeeds.
mkdir -p "$T/bin"
cat > "$T/bin/codex" <<'FAKE'
#!/bin/sh
for a; do last="$a"; done
if [ -n "${FAKE_FAIL:-}" ]; then echo "user"; echo "$last"; echo 'ERROR: {"error":{"code":"model_not_found"}} 400'; exit 1; fi
while [ $# -gt 0 ]; do [ "$1" = -o ] && echo hello > "$2"; shift; done; exit 0
FAKE
chmod +x "$T/bin/codex"
PATH="$T/bin:$PATH" FAKE_FAIL=1 "$HERE/mmo-run" codex --brief "$T/brief" --out "$T/o1" 2>/dev/null; rc=$?
if [ $rc -eq 8 ] && grep -q 'status=model' "$T/o1"; then echo "PASS run: model_not_found -> exit 8"; else echo "FAIL run: rc=$rc"; fail=1; fi
PATH="$T/bin:$PATH" "$HERE/mmo-run" codex --brief "$T/brief" --out "$T/o2" 2>/dev/null; rc=$?
if [ $rc -eq 0 ] && grep -q 'status=ok' "$T/o2"; then echo "PASS run: clean run -> ok"; else echo "FAIL run clean: rc=$rc"; fail=1; fi
exit $fail
