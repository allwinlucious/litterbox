"""Small helpers around `kitten @` shared by the tmux shim and kpane."""
import json
import os
import subprocess
import sys


class KittyError(Exception):
    pass


def state_dir(*parts):
    """Runtime files: ${XDG_STATE_HOME:-~/.local/state}/litterbox/..."""
    base = os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")
    path = os.path.join(base, "litterbox", *parts)
    os.makedirs(path, exist_ok=True)
    return path


def kitten(*args, stdin=None, check=True):
    """Run `kitten @ <args>` and return stdout as text."""
    proc = subprocess.run(
        ["kitten", "@", *[str(a) for a in args]],
        input=stdin, capture_output=True,
        text=not isinstance(stdin, bytes),
    )
    out = proc.stdout if isinstance(proc.stdout, str) else proc.stdout.decode("utf-8", "replace")
    if check and proc.returncode != 0:
        err = proc.stderr if isinstance(proc.stderr, str) else proc.stderr.decode("utf-8", "replace")
        raise KittyError(err.strip() or "kitten @ %s failed" % args[0])
    return out


def own_window_id():
    wid = os.environ.get("KITTY_WINDOW_ID", "")
    if not wid.isdigit():
        raise KittyError("not running inside a kitty window (KITTY_WINDOW_ID unset)")
    return int(wid)


class Layout:
    """One snapshot of `kitten @ ls`, indexed by window id."""

    def __init__(self):
        self.os_windows = json.loads(kitten("ls"))
        self.windows = {}   # id -> (window, tab, os_window)
        for osw in self.os_windows:
            for tab in osw["tabs"]:
                for win in tab["windows"]:
                    self.windows[win["id"]] = (win, tab, osw)

    def window(self, wid):
        if wid not in self.windows:
            raise KittyError("no kitty window with id %s" % wid)
        return self.windows[wid][0]

    def tab_of(self, wid):
        self.window(wid)
        return self.windows[wid][1]

    def os_window_of(self, wid):
        self.window(wid)
        return self.windows[wid][2]

    def tab(self, tab_id):
        for osw in self.os_windows:
            for tab in osw["tabs"]:
                if tab["id"] == tab_id:
                    return tab
        raise KittyError("no kitty tab with id %s" % tab_id)

    def tagged(self, var, value, tab_id=None):
        """Windows whose user var `var` equals `value`, in tab order."""
        found = []
        for wid, (win, tab, _) in self.windows.items():
            if tab_id is not None and tab["id"] != tab_id:
                continue
            if str(win.get("user_vars", {}).get(var)) == str(value):
                found.append(win)
        return found


def launch(*, next_to=None, location=None, cwd=None, title=None, keep_focus=True,
           hold=False, env=(), user_vars=(), bias=None, tab_match=None, kind="window",
           tab_title=None, copy_env=False, cmd=()):
    """Open a kitty window and return its id."""
    args = ["launch", "--type", kind]
    if keep_focus:
        args.append("--keep-focus")
    if not tab_match and next_to is not None:
        tab_match = "window_id:%s" % next_to   # --next-to alone uses the focused tab
    if tab_match:
        args += ["--match", tab_match]
    if next_to is not None:
        args += ["--next-to", "id:%s" % next_to]
    if location:
        args += ["--location", location]
    if cwd:
        args += ["--cwd", cwd]
    if title:
        args += ["--title", title]
    if tab_title:
        args += ["--tab-title", tab_title]
    if hold:
        args.append("--hold")
    if copy_env:                               # the caller's environment, not kitty's
        args.append("--copy-env")
    if bias:
        args += ["--bias", str(bias)]
    for item in env:
        args += ["--env", item]
    for item in user_vars:
        args += ["--var", item]
    args += list(cmd)
    out = kitten(*args).strip()
    try:
        wid = int(out.splitlines()[-1])
    except (ValueError, IndexError):
        raise KittyError("kitten @ launch returned no window id: %r" % out)
    if keep_focus and kind == "window":
        # --keep-focus keeps the focused window, but when the target tab is in
        # the background kitty still makes the new window that tab's active one.
        # Switch the tab back to its previous window; this doesn't move focus.
        win, tab, _ = Layout().windows.get(wid, ({}, {"windows": []}, None))
        if win.get("is_active") and len(tab["windows"]) > 1:
            kitten("action", "--match", "id:%d" % wid, "nth_window", "-1", check=False)
    return wid


def send_text(wid, data):
    if isinstance(data, str):
        data = data.encode("utf-8")
    kitten("send-text", "--match", "id:%s" % wid, "--stdin", stdin=data)


def side_column(layout, lead):
    """The column beside a lead: its teammates and its helpers (not stage tabs), top to bottom."""
    return [w["id"] for w in layout.tab_of(lead)["windows"]
            if w.get("user_vars", {}).get("tmux_team_of") == str(lead)
            or (w.get("user_vars", {}).get("helper_of") == str(lead)
                and w.get("user_vars", {}).get("kpane_role") != "stage")]


def equalize_column(window_ids, layout=None):
    """Give the stacked windows of one column equal heights (top to bottom)."""
    if len(window_ids) < 2:
        return
    layout = layout or Layout()
    target = sum(layout.window(w)["lines"] for w in window_ids) // len(window_ids)
    for wid in window_ids[:-1]:   # each resize only moves the divider below it
        delta = target - Layout().window(wid)["lines"]
        if delta:
            kitten("resize-window", "--match", "id:%s" % wid, "--axis", "vertical",
                   "--increment", delta, check=False)


def die(msg, code=1):
    sys.stderr.write(msg.rstrip("\n") + "\n")
    sys.exit(code)
