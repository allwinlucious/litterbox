"""Install or remove litterbox for Claude Code, Codex, Cursor CLI, Antigravity and OpenCode.

Run through ../install.sh. Every change is marked so --uninstall removes only
what this script added: hook commands end in "litterbox-hook AGENT EVENT",
text blocks sit between "# >>> litterbox >>>" and "# <<< litterbox <<<".
"""
import argparse
import glob
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
HOOK = os.path.join(ROOT, "hooks", "litterbox-hook")
STATUSLINE = os.path.join(ROOT, "hooks", "litterbox-statusline")   # Claude Code: saves usage for the board
BEGIN, END = "# >>> litterbox >>>", "# <<< litterbox <<<"
HOME = os.path.expanduser("~")
EVENTS = ("session-start", "running", "needs", "stop", "failed", "end")
CREATED = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.join(HOME, ".local", "state"),
                       "litterbox", "created")       # hook files install created (uninstall may delete only these)


def codex_home():
    return os.environ.get("CODEX_HOME") or os.path.join(HOME, ".codex")


# agent -> how to find it, where its user hooks live, file style, event map
AGENTS = {
    "claude": dict(name="Claude Code", bins=["claude"], dirs=[], path=lambda: os.path.join(HOME, ".claude", "settings.json"),
                   style="nested",
                   events={"SessionStart": "session-start", "UserPromptSubmit": "running",
                           "Notification": "needs", "Stop": "stop", "StopFailure": "failed",
                           "SessionEnd": "end"}),
    "codex": dict(name="Codex", bins=["codex"], dirs=[], path=lambda: os.path.join(codex_home(), "hooks.json"),
                  style="nested",
                  events={"SessionStart": "session-start", "UserPromptSubmit": "running",
                          "PermissionRequest": "needs", "Stop": "stop", "SessionEnd": "end"}),
    "cursor": dict(name="Cursor CLI", bins=["cursor-agent"], dirs=[], path=lambda: os.path.join(HOME, ".cursor", "hooks.json"),
                   style="cursor",
                   events={"sessionStart": "session-start", "beforeSubmitPrompt": "running",
                           "stop": "stop", "sessionEnd": "end"}),
    "agy": dict(name="Antigravity", bins=["agy"], dirs=["~/.gemini/antigravity-cli"],
                path=lambda: os.path.join(HOME, ".gemini", "config", "hooks.json"), style="agy",
                events={"SessionStart": "session-start", "PreInvocation": "running", "Stop": "stop"}),
    # OpenCode has no hook files: a plugin feeds its events to the hook (hooks/opencode-plugin.js).
    "opencode": dict(name="OpenCode", bins=["opencode"], dirs=[], style="plugin",
                     path=lambda: os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.join(HOME, ".config"),
                                               "opencode", "plugins", "litterbox.js")),
}
PLUGIN = os.path.join(ROOT, "hooks", "opencode-plugin.js")
STUB_MARK = "// litterbox: written by install.sh, removed by install.sh --uninstall"


class Skip(Exception):
    """This file can't be changed safely; report it and go on."""


class Run:
    def __init__(self, dry):
        self.dry, self.notes, self.problems = dry, [], []

    def say(self, msg):
        print(("[dry run] " if self.dry else "") + msg)

    def backup(self, path):
        base = "%s.bak-litterbox-%s" % (path, time.strftime("%Y%m%d-%H%M%S"))
        dest, n = base, 1
        while os.path.exists(dest):
            dest, n = "%s.%d" % (base, n), n + 1
        shutil.copy2(path, dest)

    def write(self, path, text, expected):
        """Replace path's contents with text, atomically, if they still equal `expected`
        (None: the file didn't exist). Writes through symlinks. Returns True if changed."""
        real = os.path.realpath(path)
        if text == expected:
            return False
        if self.dry:
            return True
        os.makedirs(os.path.dirname(real), exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(real), prefix=".litterbox-")
        try:
            with os.fdopen(fd, "w") as f:
                f.write(text)
            # Compare as late as possible, so an edit made meanwhile isn't overwritten.
            now = open(real).read() if os.path.exists(real) else None
            if now != expected:
                raise Skip("%s changed while installing; run the installer again" % path)
            if now is not None:
                shutil.copymode(real, tmp)
                self.backup(real)
            os.replace(tmp, real)
        except BaseException:
            if os.path.exists(tmp):
                os.remove(tmp)
            raise
        return True

    def remove(self, path):
        if self.dry or not os.path.lexists(path):
            return os.path.lexists(path)
        if os.path.isfile(path) and not os.path.islink(path):
            self.backup(path)
        os.remove(path)
        return True


def read(path):
    real = os.path.realpath(path)
    return open(real).read() if os.path.exists(real) else None


def command(agent, event):
    return "%s %s %s" % (shlex.quote(HOOK), agent, event)


def no_duplicates(pairs):
    keys = [k for k, _ in pairs]
    dup = next((k for k in keys if keys.count(k) > 1), None)
    if dup is not None:
        raise ValueError("duplicate key %s" % json.dumps(dup))
    return dict(pairs)


def created(path, add=None):
    """Did install create this very file (same path and inode)? With add=True/False,
    record or forget it. Recording is best effort: unrecorded files are never deleted."""
    try:
        entry = "%d\t%s" % (os.stat(path).st_ino, path)
    except OSError:
        return False
    try:
        entries = set(open(CREATED).read().splitlines())
    except OSError:
        entries = set()
    if add is None:
        return entry in entries
    new = entries | {entry} if add else {e for e in entries if not e.endswith("\t" + path)}
    if new != entries:
        try:
            os.makedirs(os.path.dirname(CREATED), exist_ok=True)
            with open(CREATED, "w") as f:
                f.write("".join(e + "\n" for e in sorted(new)))
        except OSError:
            return False
    return True


def ours(handler):
    """Exactly the command install generates: <path>/hooks/litterbox-hook AGENT EVENT."""
    if not isinstance(handler, dict):
        return False
    try:
        words = shlex.split(str(handler.get("command", "")))
    except ValueError:
        return False
    return (len(words) == 3 and words[0].endswith("/hooks/litterbox-hook")
            and words[1] in ("claude", "codex", "cursor", "agy") and words[2] in EVENTS)


# ---------------------------------------------------------------- hook files

def strip_hooks(style, data):
    """Remove litterbox handlers in place; leave everything else as it was.
    Returns True if anything was removed."""
    if style == "agy":
        group = data.get("litterbox")
        if group is None:
            return False
        if not isinstance(group, dict) or not all(
                isinstance(v, list) and all(ours(h) for h in v) for v in group.values()):
            raise Skip("its \"litterbox\" entry holds hooks that aren't ours")
        del data["litterbox"]
        return True
    hooks = data.get("hooks")
    if hooks is None:
        return False
    removed = False
    for event in list(hooks):
        groups = hooks[event]
        if not isinstance(groups, list):
            continue                               # not a shape we know: leave it
        if style == "cursor":
            kept = [h for h in groups if not ours(h)]
        else:
            kept = []
            for g in groups:
                inner = g.get("hooks") if isinstance(g, dict) else None
                if not isinstance(inner, list) or not any(ours(h) for h in inner):
                    kept.append(g)
                    continue
                rest = [h for h in inner if not ours(h)]
                if rest:
                    kept.append(dict(g, hooks=rest))
        if kept != groups:
            removed = True
            if kept:
                hooks[event] = kept
            else:
                del hooks[event]
    if removed and not hooks:
        del data["hooks"]
    return removed


def add_hooks(agent, spec, data):
    def timeout(ev):
        return 3 if (agent, ev) == ("codex", "SessionEnd") else 5   # Codex caps SessionEnd at 3 s
    if spec["style"] == "agy":
        data["litterbox"] = {ev: [{"type": "command", "command": command(agent, e), "timeout": timeout(ev)}]
                                for ev, e in spec["events"].items()}
        return
    if spec["style"] == "cursor":
        data.setdefault("version", 1)
    hooks = data.setdefault("hooks", {})
    for ev, e in spec["events"].items():
        if not isinstance(hooks.setdefault(ev, []), list):
            raise Skip("its %s hooks aren't a list" % ev)
        if spec["style"] == "cursor":
            hooks[ev].append({"command": command(agent, e)})
        else:
            hooks[ev].append({"hooks": [{"type": "command", "command": command(agent, e), "timeout": timeout(ev)}]})


def check_shape(style, data):
    if not isinstance(data, dict):
        raise Skip("it isn't a JSON object")
    if style != "agy" and "hooks" in data and not isinstance(data["hooks"], dict):
        raise Skip("its \"hooks\" value isn't an object")


def opencode_plugin(run, spec, install):
    """A two-line plugin that loads litterbox's, and OpenCode's server in the agent's own
    window instead of a shared background one (which can't know the window)."""
    path, old = spec["path"](), read(spec["path"]())
    stub = "%s\nexport { default } from %s\n" % (STUB_MARK, json.dumps(PLUGIN))
    ours = old is not None and old.startswith(STUB_MARK)
    if old is not None and not ours:
        run.problems.append("%s: left %s alone: it isn't litterbox's" % (spec["name"], path))
        return
    if install:
        run.say("%s: %s" % (spec["name"], ("added the plugin " + path) if run.write(path, stub, old)
                             else "plugin already up to date in " + path))
    elif ours and run.remove(path):
        run.say("%s: removed the plugin %s" % (spec["name"], path))
    marker = os.path.join(os.path.dirname(CREATED), "opencode-service-off")
    if install and not os.path.exists(marker):
        if opencode("service", "get", "disabled") == "true":
            return                                # the user's own setting: not ours to undo
        if run.dry or opencode("service", "set", "disabled", "true") is not None:
            if not run.dry:
                os.makedirs(os.path.dirname(marker), exist_ok=True)
                open(marker, "w").close()
            run.say("%s: each OpenCode now runs its own server, in its own window" % spec["name"])
            run.notes.append("OpenCode: stop its shared background server once with `opencode service stop`")
        else:
            run.problems.append("%s: couldn't run `opencode service set disabled true`" % spec["name"])
    elif not install and os.path.exists(marker):
        if run.dry or opencode("service", "unset", "disabled") is not None:
            if not run.dry:
                os.remove(marker)
            run.say("%s: OpenCode's shared background server is allowed again" % spec["name"])


def opencode(*args):
    try:
        r = subprocess.run(["opencode", *args], capture_output=True, text=True, timeout=30, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return r.stdout.strip() if r.returncode == 0 else None


def agent_hooks(run, agent, spec, install):
    if spec["style"] == "plugin":
        return opencode_plugin(run, spec, install)
    path = spec["path"]()
    old = read(path)
    try:
        try:
            data = json.loads(old, object_pairs_hook=no_duplicates) if old is not None else {}
        except ValueError as e:
            raise Skip("it isn't plain JSON (%s)" % e)
        check_shape(spec["style"], data)
        removed = strip_hooks(spec["style"], data)
        if agent == "claude":
            line = data.get("statusLine")
            if isinstance(line, dict) and str(line.get("command", "")).endswith("litterbox-statusline"):
                del data["statusLine"]
                removed = True
            if install and "statusLine" not in data:
                data["statusLine"] = {"type": "command", "command": shlex.quote(STATUSLINE)}
            elif install and data.get("statusLine") != {"type": "command", "command": shlex.quote(STATUSLINE)}:
                run.notes.append("%s: kept your own status line, so the board shows no Claude usage" % spec["name"])
        if install:
            add_hooks(agent, spec, data)
        elif not removed:
            return
        if not install and data in ({}, {"version": 1}) and created(path) and not os.path.islink(path):
            created(path, False) if not run.dry else None
            if run.remove(path):
                run.say("%s: removed %s (litterbox created it)" % (spec["name"], path))
            return
        text = json.dumps(data, indent=2) + "\n"
        if old is not None and json.loads(old) == data:
            text = old                             # same content: keep the user's formatting
        if run.write(path, text, old):
            if install and old is None and not run.dry and not created(path, True):
                run.notes.append("%s: couldn't record that litterbox created %s; uninstall will empty it, not delete it"
                                 % (spec["name"], path))
            run.say("%s: %s hooks in %s" % (spec["name"], "added" if install else "removed", path))
        else:
            run.say("%s: hooks already up to date in %s" % (spec["name"], path))
    except Skip as e:
        run.problems.append("%s: left %s alone: %s" % (spec["name"], path, e))


# ---------------------------------------------------------------- text blocks

BLOCK_RE = re.compile(r"\n?^%s\n.*?^%s$\n?" % (re.escape(BEGIN), re.escape(END)), re.S | re.M)


def drop_block(text, path="a file"):
    marks = [line for line in text.split("\n") if line in (BEGIN, END)]
    if marks != [BEGIN, END] * (len(marks) // 2):
        raise Skip("%s has a litterbox start or end marker without its partner; fix or remove it" % path)
    return BLOCK_RE.sub("", text)


def with_block(text, lines, path="a file"):
    """Append our block after a blank line; drop_block() restores the text exactly."""
    base = drop_block(text, path)
    if base and not base.endswith("\n"):
        base += "\n"
    return base + "\n" + "\n".join([BEGIN] + lines + [END]) + "\n"


def kitty_settings(path, seen=None):
    """allow_remote_control / listen_on / enabled_layouts set in path or its includes."""
    seen = seen if seen is not None else set()
    found = {}
    real = os.path.realpath(path)
    if real in seen or not os.path.isfile(real):
        return found
    seen.add(real)
    for line in drop_block(open(real).read(), real).splitlines():
        m = re.match(r"\s*(allow_remote_control|listen_on|enabled_layouts|include|globinclude)\s+(.+?)\s*$", line)
        if not m:
            continue
        key, value = m.groups()
        if key in ("include", "globinclude"):
            pattern = os.path.expanduser(os.path.expandvars(value))
            pattern = pattern if os.path.isabs(pattern) else os.path.join(os.path.dirname(real), pattern)
            for inc in sorted(glob.glob(pattern, recursive=True)):
                found.update(kitty_settings(inc, seen))
        else:
            found[key] = value
    return found


def socket_setting():
    if sys.platform != "darwin" and os.environ.get("XDG_RUNTIME_DIR"):
        return "unix:${XDG_RUNTIME_DIR}/kitty-{kitty_pid}"
    return "unix:kitty-{kitty_pid}"                # kitty's temp dir (per user on macOS)


def kitty_conf(run, install):
    base = os.environ.get("KITTY_CONFIG_DIRECTORY") or os.path.join(
        os.environ.get("XDG_CONFIG_HOME") or os.path.join(HOME, ".config"), "kitty")
    path = os.path.join(base, "kitty.conf")
    old = read(path)
    if not install:
        if old and BEGIN in old and run.write(path, drop_block(old, path), old):
            run.say("kitty: removed remote control settings from %s" % path)
        return
    found = kitty_settings(path)
    layouts = found.get("enabled_layouts")
    if layouts and "splits" not in layouts and "*" not in layouts:
        run.notes.append("kitty: helper windows and teammates open as splits; add `splits` to enabled_layouts in %s"
                         % path)
    if "allow_remote_control" in found or "listen_on" in found:
        if found.get("allow_remote_control") in ("socket-only", "socket", "yes", "y", "true") and "listen_on" in found:
            run.say("kitty: remote control is already on")
        else:
            run.notes.append("kitty: %s (or a file it includes) already sets %s; left it alone. litterbox needs "
                             "`allow_remote_control socket-only` and a `listen_on unix:...` socket."
                             % (path, " and ".join(k for k in ("allow_remote_control", "listen_on") if k in found)))
        return
    lines = ["# Lets coding agents open windows beside themselves (litterbox).",
             "allow_remote_control socket-only", "listen_on " + socket_setting()]
    if run.write(path, with_block(old or "", lines, path), old):
        run.say("kitty: turned on remote control in %s (restart kitty to apply)" % path)


def shell_rc(run, install):
    shell = os.path.basename(os.environ.get("SHELL", ""))
    rcs = {"zsh": os.path.join(HOME, ".zshrc"), "bash": os.path.join(HOME, ".bashrc")}
    if install and shell not in rcs:
        run.notes.append("shell: %s isn't zsh or bash; source %s/shell/init.sh yourself for Claude teammate panes"
                         % (shell or "your shell", ROOT))
        return
    line = "export LITTERBOX_DIR=%s; . \"$LITTERBOX_DIR/shell/init.sh\"" % shlex.quote(ROOT)
    for path in ([rcs[shell]] if install else rcs.values()):
        old = read(path)
        if install:
            if run.write(path, with_block(old or "", [line], path), old):
                run.say("shell: %s now loads shell/init.sh (Claude teammates as kitty panes)" % path)
        elif old and BEGIN in old and run.write(path, drop_block(old, path), old):
            run.say("shell: removed litterbox from %s" % path)


def bin_links(run, install):
    bindir = os.path.join(HOME, ".local", "bin")
    for name in ("kpane", "stage"):
        link, target = os.path.join(bindir, name), os.path.join(ROOT, "bin", name)
        current = os.readlink(link) if os.path.islink(link) else None
        if not install:
            if current == target and run.remove(link):
                run.say("bin: removed %s" % link)
            continue
        if current == target:
            continue
        if os.path.lexists(link):
            run.notes.append("bin: %s already exists and isn't ours; left it alone" % link)
            continue
        if not run.dry:
            os.makedirs(bindir, exist_ok=True)
            os.symlink(target, link)
        run.say("bin: %s -> %s" % (link, target))
    if install and bindir not in os.environ.get("PATH", "").split(os.pathsep):
        run.notes.append("bin: add %s to your PATH so `stage` and `kpane` are found" % bindir)


def found(spec):
    return any(shutil.which(b) for b in spec["bins"]) or \
        any(os.path.isdir(os.path.expanduser(d)) for d in spec["dirs"])


def main():
    p = argparse.ArgumentParser(prog="install.sh", description="Install litterbox for your coding agents.")
    p.add_argument("--agents", help="comma-separated: %s (default: the ones found)" % ",".join(AGENTS))
    p.add_argument("--dry-run", action="store_true", help="show what would change, change nothing")
    p.add_argument("--uninstall", action="store_true", help="remove everything litterbox added")
    p.add_argument("--no-kitty-conf", action="store_true", help="don't touch kitty.conf")
    p.add_argument("--no-shell", action="store_true", help="don't touch ~/.zshrc or ~/.bashrc")
    a = p.parse_args()
    run, install = Run(a.dry_run), not a.uninstall

    if a.agents:
        names = [n.strip() for n in a.agents.split(",") if n.strip()]
        unknown = [n for n in names if n not in AGENTS]
        if unknown:
            p.error("unknown agent(s): %s (choose from %s)" % (", ".join(unknown), ", ".join(AGENTS)))
    elif install:
        names = [n for n, spec in AGENTS.items() if found(spec)]
        for n, spec in AGENTS.items():
            if n not in names:
                run.say("%s: not found, skipped" % spec["name"])
    else:
        names = list(AGENTS)
    if install:
        missing = [t for t in ("jq", "kitten") if not shutil.which(t)]
        if missing:
            run.notes.append("needs %s on PATH (kitty ships kitten; jq comes with macOS 15+ or your package manager)"
                             % " and ".join(missing))

    for n in names:
        agent_hooks(run, n, AGENTS[n], install)
    steps = [] if a.no_kitty_conf or (a.uninstall and a.agents) else [kitty_conf]
    if not (a.uninstall and a.agents):            # shared parts go only with a full uninstall
        if not a.no_shell and ("claude" in names or not install):
            steps.append(shell_rc)
        steps.append(bin_links)
    for step in steps:
        try:
            step(run, install)
        except Skip as e:
            run.problems.append(str(e))

    for note in run.notes:
        print("note: " + note)
    for problem in run.problems:
        print("problem: " + problem)
    if run.problems:
        print("\nFinished with problems: what's listed above was not changed.")
        return 1
    if install and not run.dry:
        print("\nDone. Restart kitty, then start your agents from a kitty window.")
        if "codex" in names:
            print("Codex asks you to trust new hooks once: run /hooks in Codex.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
