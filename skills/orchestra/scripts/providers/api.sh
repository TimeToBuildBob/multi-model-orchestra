# Any OpenAI-compatible chat endpoint, no agent CLI: an opinion or bulk-work lane without tools.
# Pass the model as endpoint:model (mmo-run -m openrouter:deepseek/deepseek-v4-pro); there is no default.
# The lane cannot read the repo, so the brief must carry everything. See docs/lanes/api.md.
LANE_BIN="$(command -v python3 || command -v python || echo python3)"
LANE_DEFAULT_MODEL=""
LANE_FAMILY=any
LANE_RO=notools
LANE_EXTRACT=text
LANE_PROMPT=stdin
LANE_VERIFIED=2026-11-28   # run against a local Ollama; the hosted endpoints come from their docs
LANE_NOTE="python 3 and an API key variable (see docs/lanes/api.md)"
LANE_KEYS=""
# Keys: mmo-run resolves only the selected endpoint's key and URL variables from MODEL.
lane_model() {
  LANE_KEYS=""
  case "$MODEL" in
    *:*)
      local ep="${MODEL%%:*}"
      local ep_low ep_var
      ep_low="$(printf '%s' "$ep" | tr '[:upper:]' '[:lower:]')"
      ep_var="$(printf '%s' "$ep" | tr '[:lower:]' '[:upper:]' | sed 's/[^A-Z0-9]/_/g')"
      LANE_KEYS="MMO_API_${ep_var}_KEY MMO_API_${ep_var}_URL MMO_API_MAX_TOKENS MMO_API_TIMEOUT"
      case "$ep_low" in
        openrouter) LANE_KEYS="$LANE_KEYS OPENROUTER_API_KEY" ;;
        deepseek)   LANE_KEYS="$LANE_KEYS DEEPSEEK_API_KEY" ;;
        moonshot)   LANE_KEYS="$LANE_KEYS MOONSHOT_API_KEY" ;;
        zai)        LANE_KEYS="$LANE_KEYS ZAI_API_KEY" ;;
        minimax)    LANE_KEYS="$LANE_KEYS MINIMAX_API_KEY" ;;
        xai)        LANE_KEYS="$LANE_KEYS XAI_API_KEY" ;;
        mistral)    LANE_KEYS="$LANE_KEYS MISTRAL_API_KEY" ;;
        groq)       LANE_KEYS="$LANE_KEYS GROQ_API_KEY" ;;
        cerebras)   LANE_KEYS="$LANE_KEYS CEREBRAS_API_KEY" ;;
        together)   LANE_KEYS="$LANE_KEYS TOGETHER_API_KEY" ;;
        fireworks)  LANE_KEYS="$LANE_KEYS FIREWORKS_API_KEY" ;;
        gemini)     LANE_KEYS="$LANE_KEYS GEMINI_API_KEY" ;;
      esac
      ;;
  esac
}
# The endpoint's usage object goes to a side file, so stdout stays the pure answer (mmo_usage.py reads it).
lane_env() { export MMO_API_USAGE_FILE="$TMP/api-usage.json"; }
lane_cmd() {
  # mmo_api.py rejects an empty model or one without "endpoint:" with a message naming the format.
  CMD=("$LANE_BIN" "$PROVDIR/../mmo_api.py" "$MODEL")
}
