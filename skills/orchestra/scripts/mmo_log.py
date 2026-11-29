#!/usr/bin/env python3
"""Safe, locked JSONL appender for MMO_LOG. Stdlib only.

    python mmo_log.py FILE --str k=v --int k=n --float k=f --bool k=true|false --merge JSON_FRAGMENT

Auto-adds UTC `ts` when not provided. Uses an atomic mkdir lock around append so concurrent
lanes never interleave partial JSON lines.
"""
import argparse
import datetime
import json
import math
import os
import sys
import time


class Lock:
    """Atomic directory lock safe on both POSIX and Windows."""

    def __init__(self, target, wait=5.0, stale=60.0):
        self.path = os.path.abspath(target) + ".lock"
        self.wait = wait
        self.stale = stale

    def __enter__(self):
        parent = os.path.dirname(self.path)
        if parent:
            os.makedirs(parent, exist_ok=True)
        end = time.time() + self.wait
        while True:
            try:
                os.mkdir(self.path)
                return self
            except FileExistsError:
                pass
            try:
                age = time.time() - os.path.getmtime(self.path)
            except OSError:
                continue
            if age > self.stale:
                try:
                    os.rmdir(self.path)
                except OSError:
                    pass
                continue
            if time.time() > end:
                raise TimeoutError("could not acquire log lock %s" % self.path)
            time.sleep(0.05)

    def __exit__(self, *exc):
        try:
            os.rmdir(self.path)
        except OSError:
            pass
        return False


def _split_kv(item):
    if "=" not in item:
        raise ValueError("expected key=value, got %r" % item)
    k, v = item.split("=", 1)
    if not k:
        raise ValueError("empty key in %r" % item)
    return k, v


def _parse_bool(val):
    low = val.strip().lower()
    if low in ("true", "1", "yes"):
        return True
    if low in ("false", "0", "no"):
        return False
    raise ValueError("invalid bool: %r" % val)


def _parse_merge(frag):
    s = frag.strip()
    if not s:
        return {}
    if not s.startswith("{"):
        s = "{" + s.lstrip(",") + "}"
    obj = json.loads(s)
    if not isinstance(obj, dict):
        raise ValueError("--merge fragment must be a JSON object")
    return obj


def append_jsonl(path, record):
    obj = dict(record)
    if "ts" not in obj:
        obj = {"ts": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), **obj}
    parent = os.path.dirname(os.path.abspath(path))
    if parent:
        os.makedirs(parent, exist_ok=True)
    line = json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n"
    with Lock(path):
        with open(path, "a", encoding="utf-8", newline="\n") as f:
            f.write(line)


def main(argv):
    ap = argparse.ArgumentParser(prog="mmo_log.py")
    ap.add_argument("file")
    ap.add_argument("--str", dest="strs", action="append", default=[])
    ap.add_argument("--int", dest="ints", action="append", default=[])
    ap.add_argument("--float", dest="floats", action="append", default=[])
    ap.add_argument("--bool", dest="bools", action="append", default=[])
    ap.add_argument("--merge", action="append", default=[])
    a = ap.parse_args(argv)

    record = {"ts": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
    try:
        for item in a.strs:
            k, v = _split_kv(item)
            record[k] = v
        for item in a.ints:
            k, v = _split_kv(item)
            record[k] = int(v)
        for item in a.floats:
            k, v = _split_kv(item)
            fv = float(v)
            if not math.isfinite(fv):
                raise ValueError("non-finite float: %r" % v)
            record[k] = fv
        for item in a.bools:
            k, v = _split_kv(item)
            record[k] = _parse_bool(v)
        for frag in a.merge:
            record.update(_parse_merge(frag))
    except (ValueError, json.JSONDecodeError) as e:
        sys.stderr.write("mmo_log: %s\n" % e)
        return 2

    try:
        append_jsonl(a.file, record)
    except (OSError, TimeoutError) as e:
        sys.stderr.write("mmo_log: %s\n" % e)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
