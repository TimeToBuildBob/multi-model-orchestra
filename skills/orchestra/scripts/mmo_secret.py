#!/usr/bin/env python3
"""Shared secret scanner for mmo-run, mmo-cloud, mmo-advise, and mmo-lessons. Stdlib only.

    python mmo_secret.py [--label NAME] FILE [FILE ...]

Exits 0 if clean, 2 if secret-like tokens are found. Reports only file labels, line numbers,
and pattern names to stderr; never prints matched values.
"""
import argparse
import os
import re
import sys

SECRET_PATTERNS = [
    ("api-key pattern", re.compile(r"\bsk-[A-Za-z0-9_-]{16,}")),
    ("api-key pattern", re.compile(r"\bak_[A-Za-z0-9]{16,}")),
    ("GitHub token", re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}")),
    ("GitHub PAT", re.compile(r"\bgithub_pat_[A-Za-z0-9_]{20,}")),
    ("AWS access key", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("Slack token", re.compile(r"\bxox[abprs]-[A-Za-z0-9-]{10,}")),
    ("Google API key", re.compile(r"\bAIza[0-9A-Za-z_-]{30,}")),
    ("private key block", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("credential assignment", re.compile(
        r"(?i)\b(?:api[_-]?key|secret|token|passw(?:or)?d)\b\s*[:=]\s*['\"]?[A-Za-z0-9+/_-]{12,}(?=['\"\s,;]|$)"
    )),
]

LONG_TOKEN = re.compile(r"[A-Za-z0-9+/=_-]{32,}")
HEXISH = re.compile(r"^[0-9a-fA-F-]+$")
HASH_PREFIX = re.compile(r"(?i)sha\d*[-:]$")
URL_PREFIX = re.compile(r"(?i)https?://\S*$")
EXT_SUFFIX = re.compile(r"\.[A-Za-z0-9]{1,6}$")


def _is_high_entropy(tok, prefix):
    if HEXISH.match(tok):
        return False
    if HASH_PREFIX.search(prefix) or URL_PREFIX.search(prefix):
        return False
    has_lower = bool(re.search(r"[a-z]", tok))
    has_upper = bool(re.search(r"[A-Z]", tok))
    has_digit = bool(re.search(r"[0-9]", tok))
    has_alpha = has_lower or has_upper
    has_b64 = bool(re.search(r"[+/=]", tok))
    if not has_alpha or (not has_digit and not has_b64):
        return False
    # Slash-only strings with multiple path segments or file extensions are paths, not base64 keys.
    if "/" in tok and "+" not in tok and "=" not in tok:
        if EXT_SUFFIX.search(tok) or tok.count("/") >= 2:
            return False
    if has_lower and has_upper and has_digit:
        return True
    return has_b64 and (has_digit or (has_lower and has_upper))


def scan_line(line):
    """Return list of matched secret pattern labels for a single line (never the secret value)."""
    labels = []
    for label, rx in SECRET_PATTERNS:
        if rx.search(line) and label not in labels:
            labels.append(label)
    for m in LONG_TOKEN.finditer(line):
        if _is_high_entropy(m.group(0), line[: m.start()]):
            if "high-entropy token" not in labels:
                labels.append("high-entropy token")
            break
    return labels


def scan_text(text):
    """Return list of (1-based line_no, label) findings for text."""
    findings = []
    for idx, line in enumerate(text.splitlines(), 1):
        for label in scan_line(line):
            findings.append((idx, label))
    return findings


def scan_file(path):
    """Read path (UTF-8 replace) and return scan_text findings."""
    with open(path, encoding="utf-8", errors="replace") as f:
        return scan_text(f.read())


def format_findings(findings, label, limit=5):
    """Format findings concisely without ever including matched token text."""
    lines = ["%s: line %d (%s)" % (label, ln, pat) for ln, pat in findings[:limit]]
    if len(findings) > limit:
        lines.append("%s: ... and %d more line(s)" % (label, len(findings) - limit))
    return lines


def main(argv):
    ap = argparse.ArgumentParser(prog="mmo_secret.py")
    ap.add_argument("--label", help="display label for single file")
    ap.add_argument("files", nargs="+")
    a = ap.parse_args(argv)
    found = False
    for i, path in enumerate(a.files):
        label = a.label if (a.label and len(a.files) == 1 and i == 0) else os.path.basename(path)
        try:
            findings = scan_file(path)
        except OSError as e:
            sys.stderr.write("mmo_secret: cannot read %s: %s\n" % (label, e))
            return 2
        if findings:
            found = True
            for msg in format_findings(findings, label):
                sys.stderr.write(msg + "\n")
    return 2 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
