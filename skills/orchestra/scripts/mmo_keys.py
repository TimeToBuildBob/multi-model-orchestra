#!/usr/bin/env python3
"""Safe KEY=value parser for MMO key files (never executes shell code). Stdlib only.

Usage:
    mmo_keys.py check FILE                  validate syntax; exit 1 on bad lines, 0 if valid or missing
    mmo_keys.py export FILE [KEY1 KEY2 ...] emit POSIX single-quoted `export KEY='...'` lines
    mmo_keys.py json FILE [KEY1 KEY2 ...]   emit JSON object of matching keys

If keys are omitted or "*" is passed, all parsed keys are included. Syntax errors write a warning
to stderr naming only FILE (never key values or line contents) and exit 1.
"""
import json
import os
import re
import sys

VAR_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$")
EXPORT_RE = re.compile(r"^\s*export[ \t]+(.+)$")

_ESCAPES = {
    "\\": "\\",
    '"': '"',
    "'": "'",
    "n": "\n",
    "r": "\r",
    "t": "\t",
    "$": "$",
    "`": "`",
}


class KeyFileError(ValueError):
    """Syntax error in a key file; message intentionally names only the file path."""


def _parse_single_quoted(raw, path):
    end = raw.find("'", 1)
    if end == -1:
        raise KeyFileError(path)
    tail = raw[end + 1 :].strip()
    if tail and not tail.startswith("#"):
        raise KeyFileError(path)
    return raw[1:end]


def _parse_double_quoted(raw, path):
    out = []
    i = 1
    n = len(raw)
    while i < n:
        ch = raw[i]
        if ch == '"':
            tail = raw[i + 1 :].strip()
            if tail and not tail.startswith("#"):
                raise KeyFileError(path)
            return "".join(out)
        if ch == "\\" and i + 1 < n:
            nxt = raw[i + 1]
            out.append(_ESCAPES.get(nxt, "\\" + nxt))
            i += 2
            continue
        out.append(ch)
        i += 1
    raise KeyFileError(path)


def _parse_unquoted(raw, path):
    # Strip trailing inline comment (`<space>#...`), reject unquoted whitespace or shell chains.
    for i, ch in enumerate(raw):
        if ch in " \t":
            rest = raw[i:].lstrip(" \t")
            if rest == "" or rest.startswith("#"):
                return raw[:i]
            raise KeyFileError(path)
    if any(c in raw for c in (";", "&", "|", "`")) or "$(" in raw:
        raise KeyFileError(path)
    return raw


def _parse_line(line, path):
    stripped = line.strip()
    if not stripped or stripped.startswith("#"):
        return None
    m_exp = EXPORT_RE.match(line)
    body = m_exp.group(1) if m_exp else line.lstrip(" \t")
    m = VAR_RE.match(body)
    if not m:
        raise KeyFileError(path)
    key, raw_val = m.group(1), m.group(2)
    if raw_val == "":
        return key, ""
    if raw_val[0] == "'":
        return key, _parse_single_quoted(raw_val, path)
    if raw_val[0] == '"':
        return key, _parse_double_quoted(raw_val, path)
    return key, _parse_unquoted(raw_val, path)


def parse_file(path):
    """Parse KEY=value pairs from path. Raises KeyFileError(path) on invalid syntax."""
    if not path or not os.path.isfile(path):
        return {}
    out = {}
    with open(path, encoding="utf-8", errors="replace") as f:
        for raw_line in f:
            line = raw_line.rstrip("\r\n")
            parsed = _parse_line(line, path)
            if parsed is not None:
                k, v = parsed
                out[k] = v
    return out


def filter_keys(data, want=None):
    """Return subset dict matching want (all keys if want is empty/None or contains '*')."""
    if not want or "*" in want:
        return dict(data)
    allowed = set(want)
    return {k: v for k, v in data.items() if k in allowed}


def load_keys(path, want=None, *, warn=True):
    """Safely load keys from path, returning {} and warning only with path on syntax error."""
    try:
        data = parse_file(path)
    except KeyFileError:
        if warn:
            sys.stderr.write("mmo_keys: syntax error in key file %s\n" % path)
        return {}
    except OSError:
        return {}
    return filter_keys(data, want)


def posix_quote(val):
    return "'" + val.replace("'", "'\"'\"'") + "'"


def _write_utf8(text):
    sys.stdout.buffer.write(text.encode("utf-8"))


def main(argv):
    if len(argv) < 2 or argv[0] not in ("check", "export", "json"):
        sys.stderr.write("usage: mmo_keys.py check|export|json FILE [KEY...]\n")
        return 2
    cmd, path, rest = argv[0], argv[1], argv[2:]
    if_unset = False
    keys = []
    for arg in rest:
        if arg == "--if-unset":
            if_unset = True
        else:
            keys.append(arg)

    if not os.path.isfile(path):
        if cmd == "json":
            _write_utf8("{}\n")
        return 0
    try:
        data = parse_file(path)
    except KeyFileError:
        sys.stderr.write("mmo_keys: syntax error in key file %s\n" % path)
        return 1
    except OSError:
        sys.stderr.write("mmo_keys: could not read key file %s\n" % path)
        return 1

    if cmd == "check":
        return 0

    selected = filter_keys(data, keys)
    if if_unset:
        selected = {k: v for k, v in selected.items() if not os.environ.get(k)}

    if cmd == "json":
        _write_utf8(json.dumps(selected, ensure_ascii=False) + "\n")
        return 0

    lines = ["export %s=%s\n" % (k, posix_quote(v)) for k, v in selected.items()]
    if lines:
        _write_utf8("".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
