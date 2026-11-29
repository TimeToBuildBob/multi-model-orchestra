# gptme in non-interactive mode (gptme -n). Python package gptme; the binary is gptme.
LANE_BIN=gptme
LANE_DEFAULT_MODEL=""      # empty: the model from gptme's config; -m takes provider/model (groq/llama-3.3-70b-versatile)
LANE_FAMILY=any
LANE_RO=sandbox            # -t is a tool allowlist: -t read leaves only read (plus complete), so ro cannot write
LANE_EXTRACT=gptme         # --output-format json is one JSON object per message; the answer is the last assistant one
LANE_VERIFIED=2026-11-29
LANE_NOTE="pipx install gptme; set OPENAI_API_KEY, ANTHROPIC_API_KEY or OPENROUTER_API_KEY"
lane_cmd() {
  # -n implies --no-confirm, so rw approves every tool call; ro is held by the tool allowlist instead.
  CMD=(gptme -n --output-format json -w "$RUNDIR")
  [ "$MODE" = rw ] || CMD+=(-t read)
  [ -n "$MODEL" ] && CMD+=(-m "$MODEL")
  CMD+=("$PROMPT")
}
