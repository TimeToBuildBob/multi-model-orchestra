"""The one table that says which tier a lane and model belong to (mmo-roster and mmo-score import it).

    from mmo_tiers import tier_of, note_of
    tier_of("codex", "gpt-6-astra")   -> "strong"
    tier_of("grok", "grok-4.9")       -> "middle"   (no row for the id: the lane default)
    tier_of("grok", "x", default=False) -> "unknown"  (mmo-score: no guess for an id the table lacks)

Order of decision: user tier overrides ($MMO_TIERS or ~/.config/mmo/tiers), then the first matching
MODEL row (provider regex + model-name regex), then, when default=True, the lane default, then
"unknown". Tiers: strong, middle, cheap, bulk. Run `python mmo_tiers.py` to print a few probes.
"""
import fnmatch
import os
import re

TIERS = ["bulk", "cheap", "middle", "strong"]  # lowest first; mmo-score escalates along this list

ANY = r"."
CHEAP_FAMILIES = r"^(deepseek|kimi|qwen|claude-deepseek|claude-kimi|claude-minimax)$"

# (provider regex, model regex on the lower-cased id, tier). First match wins.
MODEL_TIER = [
    # strong: top models of each family
    (ANY, r"opus|fable|astra|-pro-max|ultra|gemini-4-(neon|carbon)", "strong"),
    # opencode's own free models carry ids like opencode/big-pickle that say nothing about size
    (r"^opencode$", r"^opencode/", "bulk"),
    # bulk: small, fast or free. "mini" must not match inside "gemini".
    (ANY, r"haiku|luna|flash|hydrogen|(?<![a-z])mini\b|-nano|(?<![a-z])lite|-free\b|:free\b", "bulk"),
    # cheap: a fast variant of a middle model, and the cheap vendors' own models
    (ANY, r"grok.*build-fast", "cheap"),
    (ANY, r"deepseek|kimi|qwen|minimax|glm", "cheap"),
    (CHEAP_FAMILIES, ANY, "cheap"),
    # middle: everyday workhorses
    (ANY, r"sonnet|-sol\b|grok-4\.\d|composer|gemini-4-argon|abliterated-model-large", "middle"),
]

# What a lane is usually good for (skills/orchestra/lanes.md); used only when no model row matched.
LANE_TIER = {
    "codex": "middle", "claude": "middle", "claude-agent": "middle", "grok": "middle", "gemini": "middle",
    "agy": "middle", "cursor": "middle", "copilot": "middle", "amp": "middle", "droid": "middle",
    "auggie": "middle", "kiro": "middle",
    "deepseek": "cheap", "kimi": "cheap", "qwen": "cheap", "opencode": "cheap", "cline": "cheap",
    "kilo": "cheap", "vibe": "cheap", "crush": "cheap", "goose": "cheap", "aider": "cheap",
    "pi": "cheap", "claude-deepseek": "cheap", "claude-kimi": "cheap", "claude-minimax": "cheap",
}

LANE_NOTE = {"api": "opinion or bulk only: no tools, the brief must carry everything",
             "llm": "opinion or bulk only: no tools, the brief must carry everything"}


def _native(path):
    """Git Bash hands Windows Python /c/... paths; make them openable."""
    if os.name == "nt" and path and re.match(r"^/[a-zA-Z]/", path):
        return path[1].upper() + ":" + path[2:]
    return path


def _tiers_path():
    path = _native(os.environ.get("MMO_TIERS") or "")
    if not path:
        home = _native(os.environ.get("HOME") or "") or os.path.expanduser("~")
        path = os.path.join(home, ".config", "mmo", "tiers")
    return path


def read_user_tiers(path=None):
    """Parse user tier overrides from $MMO_TIERS or ~/.config/mmo/tiers."""
    path = _native(path) if path is not None else _tiers_path()
    if not path or not os.path.isfile(path):
        return []
    rows = []
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for raw in f:
                parts = raw.split("#", 1)[0].split()
                if len(parts) == 2:
                    prov_glob, sep, model_glob = parts[0].partition("/")
                    if not sep:
                        continue
                    tier = parts[1]
                elif len(parts) == 3:
                    prov_glob, model_glob, tier = parts
                else:
                    continue
                if not prov_glob or not model_glob or tier not in TIERS:
                    continue
                rows.append((prov_glob.lower(), model_glob.lower(), tier))
    except OSError:
        return []
    return rows


def tier_of(provider, model, default=True):
    """strong, middle, cheap or bulk; "unknown" when nothing says."""
    provider, model = provider or "", (model or "").lower()
    if model:
        prov_l = provider.lower()
        for prov_glob, model_glob, tier in read_user_tiers():
            if fnmatch.fnmatchcase(prov_l, prov_glob) and fnmatch.fnmatchcase(model, model_glob):
                return tier
        for prov_re, model_re, tier in MODEL_TIER:
            if re.search(prov_re, provider) and re.search(model_re, model):
                return tier
    if default and provider in LANE_TIER:
        return LANE_TIER[provider]
    return "unknown"


def note_of(provider):
    """A short caveat for lanes that cannot touch files, else an empty string."""
    return LANE_NOTE.get(provider or "", "")


if __name__ == "__main__":
    for p, m in (("grok", "grok-4.7"), ("agy", "gemini-4-hydrogen-high"), ("api", "ablit:abliterated-model-large-flash")):
        print(p, m, tier_of(p, m))
