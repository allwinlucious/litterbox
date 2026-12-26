"""Entries for agents that work elsewhere (cloud, another PC), one JSON file each, shown by the board."""
import json
import math
import os
import re
import time
import unicodedata

DIR = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "litterbox", "remote")
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,63}")
STATES = ("running", "waiting", "review", "done", "failed")
ENDED = ("done", "failed")
OLD = 600                               # seconds: no news for this long, or ended this long ago


def clean(s):
    """Plain printable text: no control, escape, direction or line-break characters."""
    s = "" if s is None else str(s)[:500]
    return "".join(c for c in s if unicodedata.category(c)[0] != "C" and unicodedata.category(c) not in ("Zl", "Zp"))


def number(x):
    try:
        x = float(x)
    except (TypeError, ValueError, OverflowError):
        return None
    return x if math.isfinite(x) and 0 <= x < 1e11 else None


def load(path):
    """The entry in path, or None when it is missing, half-written or not an entry."""
    try:
        if not os.path.isfile(path):
            return None
        with open(path, "rb") as f:
            d = json.loads(f.read(65536).decode("utf-8"))
        if d["state"] not in STATES or number(d["at"]) is None:
            return None
        e = {k: clean(d.get(k)) for k in ("title", "place", "cli", "model", "note", "url")}
        e.update(state=d["state"], at=number(d["at"]), since=number(d.get("since")), ended=None,
                 lead=d.get("lead") if isinstance(d.get("lead"), int) else None)
        if e["state"] in ENDED:
            e["ended"] = number(d.get("ended"))
            if e["ended"] is None:
                e["ended"] = e["at"]
        if not re.fullmatch(r"https?://[\x21-\x7e]+", e["url"]):
            e["url"] = ""
        return e
    except (OSError, ValueError, KeyError, TypeError, AttributeError, RecursionError):
        return None


def entries(lead, now):
    """What a lead's board shows: entries for it or for every lead, without those that ended a while ago."""
    try:
        names = sorted(os.listdir(DIR))
    except OSError:
        return []
    out = []
    for n in names:
        if not (n.endswith(".json") and NAME.fullmatch(n[:-5])):
            continue
        e = load(os.path.join(DIR, n))
        if e and e["lead"] in (None, lead) and not (e["ended"] is not None and now - e["ended"] >= OLD):
            out.append(e)
    return out


def path_of(name):
    if not NAME.fullmatch(name):
        raise ValueError("a name is letters, digits, '.', '_' or '-', at most 64, not starting with a sign: %r" % name)
    return os.path.join(DIR, name + ".json")


def write(name, entry):
    """Write one entry atomically. Without "since", the running entry's is kept."""
    path = path_of(name)
    now = time.time()
    old = load(path)
    ended = entry["state"] in ENDED
    d = {k: v for k, v in entry.items() if v is not None}
    if "since" not in d:
        keep = old and old["since"] is not None and (ended or old["ended"] is None)
        d["since"] = old["since"] if keep else now
    if ended:
        d["ended"] = old["ended"] if old and old["ended"] is not None else now
    d["at"] = now
    os.makedirs(DIR, mode=0o700, exist_ok=True)
    tmp = os.path.join(DIR, ".%s.%d" % (name, os.getpid()))
    with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        json.dump(d, f)
    os.replace(tmp, path)


def remove(name):
    try:
        os.remove(path_of(name))
    except FileNotFoundError:
        pass
