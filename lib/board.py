#!/usr/bin/env python3
"""litterbox board: the stage tabs a lead opened, live, and each agent CLI's usage.

  board.py --lead WINDOW [--once]      (kpane board opens it beside you)

Agents that work elsewhere come from the files `kpane remote set` writes; with any of
them, the agents are grouped by place.

Each stage's state comes from litterbox's hooks (agent_state) or, once it ended,
from its exit file. The CLI and model come from the processes in its window.
Usage: Codex from its session files, Claude Code from what litterbox-statusline
saved, Cursor CLI (team plans) from Cursor's server with the CLI's own login, every
5 minutes. Antigravity keeps none: it shows a dash.
Only ever reads.
"""
import argparse
import calendar
import glob
import json
import math
import os
import re
import shutil
import select
import signal
import subprocess
import sys
import threading
import time
import unicodedata
import urllib.request

import remote

CLIS = ("claude", "codex", "cursor-agent", "agy", "opencode")
INTERPRETERS = ("node", "bun", "sh", "bash", "zsh", "python3")
STATE = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "litterbox")


def rgb(h):
    return "\x1b[38;2;%d;%d;%dm" % tuple(int(h[i:i + 2], 16) for i in (1, 3, 5))


MAIN, AGENT, OK, AMBER, WARN, DIM, FAINT = map(rgb, ("#7dd3fc", "#c4b5fd", "#86efac", "#fcd34d", "#fca5a5",
                                                     "#6b7280", "#3f4654"))
B, OFF = "\x1b[1m", "\x1b[0m"
ANSI = re.compile(r"\x1b\[[0-9;]*m|\x1b\]8;;[^\x1b]*\x1b\\")     # colours and hyperlinks


def width(c):
    if unicodedata.combining(c):
        return 0
    return 2 if unicodedata.east_asian_width(c) in "WF" else 1


def vis(s):
    return sum(map(width, ANSI.sub("", s)))


def pad(s, n):
    return s + " " * max(n - vis(s), 0)


def cut(s, n):
    """Clip plain text to n columns."""
    if vis(s) <= n:
        return s
    out, used = "", 0
    for c in s:
        used += width(c)
        if used > n - 1:
            break
        out += c
    return out + "…"


def clean(s):
    return re.sub(r"[\x00-\x1f\x7f]", "", str(s))


def clock(s):
    s = max(int(s), 0)
    if s >= 86400:
        return "%dd%02d" % (s // 86400, s % 86400 // 3600)
    return "%d:%02d" % (s // 60, s % 60) if s < 3600 else "%dh%02d" % (s // 3600, s % 3600 // 60)


# ------------------------------------------------------------------ data

def kitty_ls():
    try:
        r = subprocess.run(["kitten", "@", "ls"], capture_output=True, text=True, timeout=10)
        return json.loads(r.stdout) if r.returncode == 0 else []
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return []


def processes():
    """pid -> (ppid, argv words)"""
    try:
        out = subprocess.run(["ps", "-axo", "pid=,ppid=,args="], capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.TimeoutExpired):
        return {}
    procs = {}
    for line in out.splitlines():
        parts = line.split(None, 2)
        if len(parts) >= 2 and parts[0].isdigit() and parts[1].isdigit():
            procs[int(parts[0])] = (int(parts[1]), (parts[2] if len(parts) > 2 else "").split())
    return procs


def agent_in(pid, procs):
    """(cli, model) of the first agent CLI at or below pid, or ("", "")."""
    kids = {}
    for p, (pp, _) in procs.items():
        kids.setdefault(pp, []).append(p)
    todo, seen = [pid], set()
    while todo:
        p = todo.pop(0)
        if p in seen or p not in procs and p != pid:
            continue
        seen.add(p)
        words = procs.get(p, (0, []))[1]
        if words and os.path.basename(words[0]) in INTERPRETERS:   # node /path/codex ..., sh /path/agy ...
            words = words[1:]
        if words and os.path.basename(words[0]) in CLIS:
            model = ""
            for i, w in enumerate(words):
                if w in ("-m", "--model") and i + 1 < len(words):
                    model = words[i + 1]
                elif w.startswith("--model="):
                    model = w.split("=", 1)[1]
            return os.path.basename(words[0]), model
        todo += sorted(kids.get(p, []))
    return "", ""


class Stages:
    """Remembers when each stage was first seen, where the system can't say when it started."""

    def __init__(self):
        self.first = {}

    def read(self, ls, lead, procs, now):
        pid = os.environ.get("KITTY_PID", "")
        lead_row, rows = None, []
        for osw in ls:
            for tab in osw.get("tabs", []):
                for w in tab.get("windows", []):
                    v = w.get("user_vars", {})
                    if w.get("id") == lead:
                        cli, model = agent_in(w.get("pid", 0), procs)
                        lead_row = dict(cli=cli, model=model, state=v.get("agent_state", ""))
                    if v.get("helper_of") != str(lead) or v.get("kpane_role") != "stage":
                        continue
                    base = os.path.join(STATE, "stages", "%s-%s" % (pid, w["id"]))
                    start = self.first.setdefault(w["id"], now)
                    try:
                        st = os.stat(base + ".log")
                        start = getattr(st, "st_birthtime", start)
                    except OSError:
                        pass
                    end = None
                    try:
                        with open(base + ".exit") as f:
                            state = "done" if f.read().strip() == "0" else "failed"
                        end = os.path.getmtime(base + ".exit")
                    except OSError:
                        state = {"needs": "needs", "failed": "failed"}.get(v.get("agent_state"), "working")
                    cli, model = agent_in(w.get("pid", 0), procs)
                    rows.append(dict(id=w["id"], name=clean(v.get("kpane_stage") or w.get("title", "")), cli=cli,
                                     model=clean(model), state=state, secs=(end or now) - start))
        rows.sort(key=lambda r: r["id"])
        return lead_row, rows


def when(x):
    """A reset time as epoch seconds: a number (seconds or ms) or an ISO string."""
    if isinstance(x, (int, float)):
        return x / 1000 if x > 1e11 else x
    try:
        return calendar.timegm(time.strptime(str(x)[:19], "%Y-%m-%dT%H:%M:%S"))
    except ValueError:
        return None


def window(label, pct, reset, now):
    reset = when(reset) if reset is not None else None
    if reset is not None and reset <= now:      # the window has reset since this was saved
        return (label, 0.0, None)
    return (label, float(pct), reset)


def claude_lines(now):
    """[(label, windows)], one line per Claude account: ~/.claude, and each ~/.claude-NAME with a
    login of its own. The status line saves each one's figures."""
    names = ["claude"]
    for d in sorted(glob.glob(os.path.expanduser("~/.claude-*"))):
        try:
            with open(os.path.join(d, ".claude.json")) as f:
                if "oauthAccount" in json.load(f):
                    names.append(os.path.basename(d)[1:])
        except (OSError, ValueError):
            pass
    return [(n.replace("-", " ", 1), claude_usage(now, n)) for n in names]


def claude_usage(now, account="claude"):
    try:
        with open(os.path.join(STATE, "usage", account + ".json")) as f:
            rl = json.load(f)
        out = []
        for key, label in (("five_hour", "5h"), ("seven_day", "7d")):
            w = rl.get(key) or {}
            if isinstance(w.get("used_percentage"), (int, float)):
                out.append(window(label, w["used_percentage"], w.get("resets_at"), now))
        return out or None
    except (OSError, ValueError, AttributeError):
        return None


def find_key(obj, key):
    if isinstance(obj, dict):
        if key in obj:
            return obj[key]
        obj = list(obj.values())
    if isinstance(obj, list):
        for x in obj:
            r = find_key(x, key)
            if r is not None:
                return r
    return None


FETCH_EVERY = 300
_fetching = {}


def cursor_fetch():
    """Save this month's Cursor spend and limit, asked of Cursor with the Cursor CLI's own
    login from the macOS keychain. Saves the numbers only, never the login."""
    try:
        tok = subprocess.run(["security", "find-generic-password", "-s", "cursor-access-token", "-w"],
                             capture_output=True, text=True, timeout=10).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return
    if not tok:
        return
    base = os.environ.get("LITTERBOX_CURSOR_API", "https://api2.cursor.sh").rstrip("/") + "/aiserver.v1.DashboardService/"

    def call(name, body):
        req = urllib.request.Request(base + name, data=json.dumps(body).encode(), method="POST",
                                     headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json",
                                              "Connect-Protocol-Version": "1"})
        with urllib.request.urlopen(req, timeout=15) as r:
            return json.load(r)
    try:
        me = call("GetMe", {})
        spend = call("GetTeamSpend", {"teamId": me["teamId"], "userId": me["userId"]})
        row = next(r for r in spend.get("teamMemberSpend", []) if r.get("userId") == me["userId"])
        limit = row.get("effectivePerUserLimitDollars") or row.get("monthlyLimitDollars")
        saved = {"spent": row.get("spendCents", 0) / 100, "limit": float(limit),
                 "reset": int(spend["nextCycleStart"]) / 1000 if spend.get("nextCycleStart") else None, "at": time.time()}
    except (OSError, ValueError, KeyError, TypeError, StopIteration):
        return
    save("cursor", saved)


def save(cli, saved):
    d = os.path.join(STATE, "usage")
    os.makedirs(d, exist_ok=True)
    tmp = os.path.join(d, ".%s.json.%d" % (cli, os.getpid()))
    with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        json.dump(saved, f)
    os.replace(tmp, os.path.join(d, cli + ".json"))


def saved(cli, fetch, now, wait, every=None):
    """What fetch last saved for this CLI, asking again every 5 minutes (in the background unless wait)."""
    path = os.path.join(STATE, "usage", cli + ".json")
    st = _fetching.setdefault(cli, {"tried": 0.0, "busy": False})
    try:
        at = os.path.getmtime(path)
    except OSError:
        at = 0
    if now - max(at, st["tried"]) >= (every or FETCH_EVERY) and not st["busy"]:
        st["tried"] = now
        if wait:
            fetch()
        else:
            st["busy"] = True

            def run():
                try:
                    fetch()
                finally:
                    st["busy"] = False
            threading.Thread(target=run, daemon=True).start()
    with open(path) as f:
        return json.load(f)


def cursor_usage(now, wait=False):
    """[("mo", percent, reset, "$spent/$limit")] from the saved numbers; asks Cursor again every 5 minutes."""
    try:
        c = saved("cursor", cursor_fetch, now, wait)
        label, pct, reset = window("mo", 100 * c["spent"] / c["limit"], c.get("reset"), now)
        return [(label, pct, reset, "$%d/$%d" % (c["spent"], c["limit"]))]
    except (OSError, ValueError, KeyError, TypeError, ZeroDivisionError):
        return None


AGY_GROUPS = {"gemini": "gem", "3p": "c+g"}       # bucket id prefix -> short name; 3p is Claude and GPT


def agy_fetch():
    """Save the quota used in each Antigravity model group, from `agy usage --json`."""
    try:
        r = subprocess.run(["agy", "usage", "--json"], capture_output=True, text=True, timeout=60)
        groups = []
        for g in json.loads(r.stdout)["command"]["data"]["groups"]:
            wins = []
            for b in g.get("buckets", []):
                if b.get("disabled") or not isinstance(b.get("remaining_fraction"), (int, float)):
                    continue
                wins.append({"label": {"weekly": "wk"}.get(b.get("window"), b.get("window", "?")),
                             "used": 100 * (1 - b["remaining_fraction"]), "reset": b.get("reset_time")})
            if wins:
                prefix = str(g["buckets"][0].get("id", "")).split("-")[0]
                groups.append({"name": AGY_GROUPS.get(prefix, prefix[:3]), "windows": wins})
    except (OSError, subprocess.TimeoutExpired, ValueError, KeyError, TypeError, IndexError):
        return
    if groups:
        save("agy", {"groups": groups, "at": time.time()})


OPENCODE_NAMES = {"meta": "muse"}               # provider id -> what the board calls it


def opencode_fetch():
    """Save what OpenCode spent this month on each signed-in provider (API keys have no limit
    to show), from `opencode auth list` and `opencode stats`."""
    t = time.localtime()

    def ask(*args):
        r = subprocess.run(["opencode", *args], capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL)
        return json.loads(r.stdout)
    try:
        spent = {p["id"]: 0.0 for p in ask("auth", "list", "--format", "json")}
        for m in ask("stats", "--days", str(t.tm_mday - 1), "--json").get("models") or []:
            pid = m["model"]["providerID"]
            spent[pid] = spent.get(pid, 0.0) + float(m.get("cost") or 0)
    except (OSError, subprocess.TimeoutExpired, ValueError, KeyError, TypeError):
        return
    nxt = time.mktime((t.tm_year + (t.tm_mon == 12), t.tm_mon % 12 + 1, 1, 0, 0, 0, 0, 0, -1))
    save("opencode", {"providers": spent, "spent": sum(spent.values()), "limit": None, "reset": nxt, "at": time.time()})


def opencode_usage(now, wait=False):
    """[("oc <provider>", [("mo", None, reset, "$spent")])], one per provider: a spend, with no gauge."""
    try:
        c = saved("opencode", opencode_fetch, now, wait)
        reset = c.get("reset")
        reset = reset if reset and reset > now else None
        out = [("oc " + OPENCODE_NAMES.get(pid, pid), [("mo", None, reset, "$%.2f" % cost)])
               for pid, cost in sorted(c["providers"].items())]
        return out or [("opencode", None)]
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return [("opencode", None)]


def agy_usage(now, wait=False):
    """[(cli label, windows)] per Antigravity model group, 5h first; [("agy", None)] when unknown."""
    try:
        out = []
        for g in saved("agy", agy_fetch, now, wait)["groups"]:
            wins = sorted((window(w["label"], w["used"], w.get("reset"), now) for w in g["windows"]),
                          key=lambda w: w[0] != "5h")
            out.append(("agy " + g["name"], wins))
        return out or [("agy", None)]
    except (OSError, ValueError, KeyError, TypeError):
        return [("agy", None)]


def codex_accounts():
    """[(name, home)]: ~/.codex, then each ~/.codex-NAME that has a login of its own."""
    out = [("codex", os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex"))]
    for d in sorted(glob.glob(os.path.expanduser("~/.codex-*"))):
        if os.path.isdir(d) and os.path.exists(os.path.join(d, "auth.json")):
            out.append((os.path.basename(d)[1:], d))
    return out


def codex_fetch(name, home):
    """Save this account's 5h and weekly use, asked of Codex's app-server for that account."""
    try:
        p = subprocess.Popen(["codex", "app-server"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, text=True, env=dict(os.environ, CODEX_HOME=home),
                             start_new_session=True)
    except OSError:
        return
    try:
        for msg in ({"id": 1, "method": "initialize", "params": {"clientInfo": {"name": "litterbox", "version": "1"}}},
                    {"method": "initialized"}, {"id": 2, "method": "account/rateLimits/read"}):
            p.stdin.write(json.dumps(dict(msg, jsonrpc="2.0")) + "\n")
        p.stdin.flush()
        end = time.time() + 20
        while time.time() < end:
            if not select.select([p.stdout], [], [], 0.5)[0]:
                continue
            line = p.stdout.readline()
            if not line:
                return
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if d.get("id") == 2:
                rl, wins = (d.get("result") or {}).get("rateLimits") or {}, []
                for key in ("primary", "secondary"):
                    w = rl.get(key) or {}
                    if isinstance(w.get("usedPercent"), (int, float)):
                        mins = w.get("windowDurationMins") or 0
                        wins.append({"label": {300: "5h", 10080: "wk"}.get(mins, "%dh" % (mins // 60)),
                                     "used": w["usedPercent"], "reset": w.get("resetsAt")})
                if wins:
                    save(name, {"windows": wins, "at": time.time()})
                return
    except (OSError, ValueError):
        return
    finally:
        p.kill()
        p.wait()


def codex_lines(now, wait=False):
    """[(label, windows)], one line per Codex account; asks each account every 2 minutes. With one
    account whose app-server can't be asked, the newest session file is the fallback."""
    out = []
    for name, home in codex_accounts():
        try:
            c = saved(name, lambda n=name, h=home: codex_fetch(n, h), now, wait, every=120)
            wins = [window(w["label"], w["used"], w.get("reset"), now) for w in c["windows"]]
        except (OSError, ValueError, KeyError, TypeError):
            wins = None
        out.append((name.replace("-", " ", 1), wins))
    if len(out) == 1 and not out[0][1]:
        out = [("codex", codex_usage(now))]
    return out


def codex_usage(now):
    home = os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex")
    days = sorted(glob.glob(os.path.join(home, "sessions", "*", "*", "*")))[-3:]
    files = sorted((f for d in days for f in glob.glob(os.path.join(d, "*.jsonl"))), key=os.path.getmtime)
    for path in reversed(files[-5:]):
        try:
            with open(path, "rb") as f:
                f.seek(0, 2)
                f.seek(max(0, f.tell() - 512 * 1024))
                lines = f.read().decode("utf-8", "replace").splitlines()
        except OSError:
            continue
        for line in reversed(lines):
            if '"rate_limits"' not in line:
                continue
            try:
                rl = find_key(json.loads(line), "rate_limits")
            except ValueError:
                continue
            out = []
            for key in ("primary", "secondary"):
                w = (rl or {}).get(key) or {}
                if isinstance(w.get("used_percent"), (int, float)):
                    mins = w.get("window_minutes") or 0
                    label = {300: "5h", 10080: "wk"}.get(mins, "%dh" % (mins // 60) if mins else key[:4])
                    out.append(window(label, w["used_percent"], w.get("resets_at"), now))
            if out:
                return out
    return None


# ------------------------------------------------------------------ drawing

def box(title, right, lines, w, color):
    top = color + "╭─ " + OFF + B + title + OFF + " " + color
    right = " " + right + " " if right else ""
    out = [top + "─" * max(w - vis(top) - vis(right) - 1, 1) + OFF + DIM + right + OFF + color + "╮" + OFF]
    for line in lines:
        out.append(color + "│ " + OFF + pad(line, w - 4) + color + " │" + OFF)
    out.append(color + "╰" + "─" * (w - 2) + "╯" + OFF)
    return out


def rail(n, now, live):
    if n <= 0:
        return ""
    if not live:
        return FAINT + "─" * n + OFF
    cells, color = ["─"] * n, [FAINT] * n
    step = int(now / 0.11)
    for k in range(0, n, 12):                    # a packet every 12 cells, moving out to the agent
        p = (k + step) % n
        cells[(p - 1) % n], color[(p - 1) % n] = "•", MAIN
        cells[p], color[p] = "●", B + MAIN
    return "".join(c + x + OFF for c, x in zip(color, cells))


def gauge(pct, cells=5):
    full = min(round(pct / 100 * cells), cells)
    return (WARN if pct >= 80 else MAIN) + "▰" * full + FAINT + "▱" * (cells - full) + OFF


PLACES = {"mac": "Mac", "pc": "PC", "cloud": "Cloud"}


def place_of(e):
    return PLACES.get(e["place"].lower(), e["place"] or "elsewhere")


def row(elbow, name, who, color, mark, word, secs, inner, now, live, url="", dim=False):
    """One agent: the rail from the lead, on which a light runs while it works, then name, model, state and time."""
    name_w = 14 if inner >= 66 else 9
    name = cut(name or "-", name_w)
    if url:
        name = "\x1b]8;;%s\x1b\\%s\x1b]8;;\x1b\\" % (url, name)
    cols = " " + pad((DIM if dim else B) + name + OFF, name_w + 1)
    if inner >= 58:
        cols += pad(DIM + cut(who or "-", 18) + OFF, 19)
    cols += color + mark + OFF + (" " + pad(color + word + OFF, 10) if inner >= 36 else "") + DIM + "%6s" % secs + OFF
    return FAINT + " " + elbow + OFF + rail(max(inner - 2 - vis(cols), 0), now, live) + cols


def elsewhere(e, elbow, pipe, inner, now, motion, phase):
    """The lines of one agent from the remote files: its row, then its note or how old the news is."""
    age = now - e["at"]
    stale = e["ended"] is None and age >= remote.OLD
    state = e["state"]
    pulse = math.sin(now * 5) > 0 or not motion
    spin = "◐◓◑◒"[int(now / 0.15) % 4] if motion else "◐"
    color, mark = {"running": (MAIN, spin), "waiting": (AMBER, "◌"), "review": (AGENT, "◇"),
                   "done": (OK, "✓"), "failed": (WARN, "✗")}[state]
    if stale:
        color = DIM
    secs = "-" if e["since"] is None else clock((e["ended"] or (e["at"] if stale else now)) - e["since"])
    out = [row(elbow, e["title"], (e["cli"] + " " + e["model"]).strip(), color, mark, state, secs, inner,
               now + phase, state == "running" and not stale and motion, e["url"], stale)]
    note = "  ·  ".join(x for x in ("no news for %d min" % (age // 60) if stale else "", e["note"]) if x)
    if note:
        color = AMBER if state == "waiting" and not stale and pulse else DIM
        out.append(FAINT + " " + pipe + OFF + "   " + color + cut(note, inner - 5) + OFF)
    return out


def frame(lead, rows, usage, w, now, motion=True, others=()):
    inner = w - 4
    spin = "◐◓◑◒"[int(now / 0.15) % 4] if motion else "◐"
    pulse = math.sin(now * 5) > 0 or not motion
    who = lambda r: (r["cli"] + " " + r["model"]).strip() or "-"
    lines = []
    if lead:
        lines.append(cut(MAIN + "◆" + OFF + " lead  " + DIM + who(lead) + OFF, 999))
    places = {}
    for e in others:
        places.setdefault(place_of(e), []).append(e)

    def heading(place):
        lines.append(AGENT + B + " " + cut(place, inner - 1) + OFF)

    if others and (rows or "Mac" in places):
        heading("Mac")
    for i, r in enumerate(rows):
        live = r["state"] == "working"
        color, mark, word = {"working": (MAIN, spin, "working"),
                             "needs": ((B if pulse else DIM) + AMBER, "●", "needs you"),
                             "done": (OK, "✓", "done"), "failed": (WARN, "✗", "failed")}[r["state"]]
        elbow = "└" if i == len(rows) - 1 and "Mac" not in places else "├"
        lines.append(row(elbow, r["name"], who(r), color, mark, word, clock(r["secs"]), inner, now + i * 0.37, live and motion))
    for place in sorted(places, key=lambda p: ({"Mac": 0, "PC": 1, "Cloud": 2}.get(p, 3), p)):
        if place != "Mac":
            heading(place)
        for i, e in enumerate(places[place]):
            last = i == len(places[place]) - 1
            lines += elsewhere(e, "└" if last else "├", " " if last else "│", inner, now, motion, i * 0.37)
    if not rows and not others:
        lines.append(DIM + "  no agents yet" + OFF)
    out = box("agents", "", lines, w, MAIN)

    u, none = [], []
    for cli, wins in usage:
        if not wins:
            none.append(cli)
            continue
        parts = []
        # Windows run short to long; once a longer one is full, the shorter ones don't matter.
        full = [i for i, win in enumerate(wins) if win[1] is not None and round(win[1]) >= 100]
        wins = wins[full[-1]:] if full else wins
        for win in wins:
            label, pct, reset = win[:3]
            if pct is None:                       # a spend with no limit: no gauge
                part = DIM + label + OFF
            else:
                part = "%s %s %s%3d%%%s" % (DIM + label + OFF, gauge(pct), WARN if pct >= 80 else "", round(pct), OFF)
            if reset is not None:
                part += " " + DIM + pad("↻" + clock(reset - now), 6) + OFF
            if len(win) > 3:
                part += " " + DIM + win[3] + OFF
            parts.append(part)
        hot = any(win[1] is not None and win[1] >= 80 for win in wins)
        line = pad(cli, 9) + " " + "  ".join(parts) + ("  " + WARN + B + "⚠" + OFF if hot and pulse else "")
        if vis(line) <= inner:
            u.append(line)
        else:                                     # narrow: one window per line
            for k, part in enumerate(parts):
                u.append(pad(cli if k == 0 else "", 9) + " " + part)
    if none:
        u.append(DIM + "    ".join(c + "  —" for c in none) + OFF)
    return out + box("usage", "", u, w, AGENT)


def main():
    p = argparse.ArgumentParser(prog="board", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--lead", type=int, required=True)
    p.add_argument("--once", action="store_true", help="draw once, without moving parts, and exit")
    a = p.parse_args()
    stages = Stages()
    data, read_at, drawn_size = None, 0.0, None
    if not a.once:
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
        sys.stdout.write("\x1b[?1049h\x1b[?25l")   # the alternate screen: no scrollback for old frames to pile up in
    try:
        while True:
            now = time.time()
            if data is None or now - read_at >= 2:
                lead, rows = stages.read(kitty_ls(), a.lead, processes(), now)
                usage = claude_lines(now) + codex_lines(now, wait=a.once) + [("cursor", cursor_usage(now, wait=a.once))]
                usage += agy_usage(now, wait=a.once)
                usage += opencode_usage(now, wait=a.once)
                data, read_at = (lead, rows, usage, remote.entries(a.lead, now)), now
            else:                                  # keep the clocks of running stages ticking
                for r in data[1]:
                    if r["state"] in ("working", "needs"):
                        r["secs"] += 0.11
            size = shutil.get_terminal_size((80, 24))
            w = max(min(size.columns, 100), 30)
            text = frame(*data[:3], w, now, motion=not a.once, others=data[3])
            if a.once:
                print("\n".join(text))
                return 0
            clear = "\x1b[2J" if size != drawn_size else ""      # resized: start from a blank screen
            drawn_size = size
            sys.stdout.write(clear + "\x1b[H" + "\x1b[K\n".join(text[:size.lines]) + "\x1b[K\x1b[J")
            sys.stdout.flush()
            time.sleep(0.11)
    finally:
        if not a.once:
            sys.stdout.write("\x1b[?25h\x1b[?1049l")
            sys.stdout.flush()


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (KeyboardInterrupt, BrokenPipeError):
        sys.exit(0)
