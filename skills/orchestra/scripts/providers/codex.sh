# OpenAI GPT through the Codex CLI (ChatGPT plan or API key).
LANE_BIN=codex
LANE_DEFAULT_MODEL=gpt-6.1-sol
LANE_FAMILY=openai
LANE_RO=sandbox            # the CLI's own read-only sandbox
LANE_EXTRACT=answer-file   # -o writes the final message itself
LANE_VERIFIED=2026-11-21
LANE_NOTE="install the Codex CLI and sign in with ChatGPT (codex login)"
LANE_KEYS="OPENAI_API_KEY"
# Adaptive stdin: short prompts stay on the CLI for compatibility; prompts > 6000 bytes
# switch to stdin (`codex exec ... -`) so Windows/large briefs do not hit command-line length limits.
lane_cmd() {
  local sandbox=(-s read-only)
  [ "$MODE" = rw ] && sandbox=(--approve-for-me)
  CMD=(codex exec --skip-git-repo-check -C "$RUNDIR" -m "$MODEL"
       -c model_reasoning_effort="$EFFORT" "${sandbox[@]}" -o "$ANS")
  local nbytes
  nbytes="$(wc -c < "$PROMPT_FILE" 2>/dev/null | tr -d ' ')"
  if [ "${nbytes:-0}" -gt 6000 ]; then
    LANE_PROMPT=stdin
    CMD+=(-)
  else
    LANE_PROMPT=arg
    CMD+=("$PROMPT")
  fi
}
