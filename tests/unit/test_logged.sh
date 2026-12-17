#!/bin/bash
# Unit tests for lib/logged.py, the terminal relay stages run under. Each case runs it
# on a fresh pseudo-terminal, the way a stage tab does.
. "$(dirname "$0")/lib.sh"
results=$(python3 - "$ROOT/lib" "$T" <<'PEOF'
import fcntl, os, pty, select, signal, struct, subprocess, sys, termios, threading, time
lib, t = sys.argv[1:]
logged = os.path.join(lib, "logged.py")

def start(cmd, cols=160, delay_fork=False, erase=None):
    """Run logged.py CMD on a new terminal; return (process, master, slave)."""
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, cols, 0, 0))
    if erase:
        attrs = termios.tcgetattr(slave); attrs[6][termios.VERASE] = erase
        termios.tcsetattr(slave, termios.TCSANOW, attrs)
    argv = [sys.executable, logged, t + "/log", *cmd]
    if delay_fork:                 # the parent is slow after the fork: the command must still see the size
        argv = [sys.executable, "-c", (
            "import os, pty, sys, time; sys.argv = sys.argv[1:]; sys.path.insert(0, %r); real = pty.fork\n"
            "def fork():\n    p = real()\n    p[0] and time.sleep(0.5)\n    return p\n"
            "pty.fork = fork; import logged; sys.exit(logged.main())") % lib, logged, t + "/log", *cmd]
    p = subprocess.Popen(argv, stdin=slave, stdout=slave, stderr=slave, start_new_session=True)
    return p, master, slave

def finish(p, master, timeout=10, feed=b"", after=b""):
    """Read everything until it exits, writing FEED once AFTER has shown; return (code or None, output)."""
    out, end = b"", time.time() + timeout
    def writer():
        while after not in out and time.time() < end:
            time.sleep(0.05)
        view = memoryview(feed)
        while view and time.time() < end:
            if select.select([], [master], [], 0.1)[1]:
                view = view[os.write(master, view[:4096]):]
    w = threading.Thread(target=writer, daemon=True); w.start()
    quiet = None                     # once it has exited: read on until nothing more comes
    while time.time() < end:
        if select.select([master], [], [], 0.1)[0]:
            try:
                out += os.read(master, 65536); quiet = None
                continue
            except OSError:
                break                # Linux: the other side is gone and drained
        if p.poll() is not None:
            quiet = quiet or time.time()
            if time.time() - quiet > 0.5:
                break
    code = p.poll()
    if code is None:
        p.kill(); p.wait()
    end = 0; w.join()
    return code, out.decode("utf-8", "replace")

def check(name, good, detail=""):
    print(("PASS " if good else "FAIL ") + name + ("" if good else ": " + detail.replace("\n", " ")[:300]))

# 1. A big paste into a command that is busy writing must not freeze both sides.
child = ("import os, sys, time, tty; tty.setraw(0); os.write(1, b'RAW'); time.sleep(0.5); "
         "sys.stdout.buffer.write(b'x' * 262144); sys.stdout.flush(); os.read(0, 1)")
p, m, s = start([sys.executable, "-c", child])
code, out = finish(p, m, 15, b"y" * 262144, after=b"RAW")
check("paste_while_printing_does_not_deadlock", code == 0 and out.count("x") >= 262144, "code=%s got=%d" % (code, out.count("x")))

# 3. The command sees the real size from its first instruction.
p, m, s = start(["stty", "size"], delay_fork=True)
code, out = finish(p, m)
check("size_set_before_command_starts", "24 160" in out, out)

# 4. Commands start as `sh` starts them, with default signal handling.
script = os.path.join(t, "noshebang"); open(script, "w").write("echo from-script\n"); os.chmod(script, 0o755)
code, out = finish(*start([script])[:2])
check("script_without_shebang_runs", code == 0 and "from-script" in out, "code=%s %s" % (code, out))
plain = os.path.join(t, "notexec"); open(plain, "w").write("echo x\n"); os.chmod(plain, 0o644)
code, out = finish(*start([plain])[:2])
check("not_executable_is_126", code == 126, "code=%s %s" % (code, out))
code, out = finish(*start(["nosuchcmd-xyz"])[:2])
check("missing_command_is_127", code == 127, "code=%s %s" % (code, out))
code, out = finish(*start(["sh", "-c", "kill -PIPE $$; echo survived"])[:2])
check("sigpipe_is_not_ignored", code == 141 and "survived" not in out, "code=%s %s" % (code, out))

# 5. Stopped by a signal: the terminal is restored and the command's whole group is gone.
pidfile = os.path.join(t, "pid")
p, m, s = start(["sh", "-c", "trap '' HUP TERM; echo $$ > %s; sleep 30" % pidfile])
end = time.time() + 5
while not os.path.exists(pidfile) and time.time() < end:
    time.sleep(0.05)
time.sleep(0.2)
if not os.path.exists(pidfile):
    check("term_command_started", False, finish(p, m, 2)[1]); sys.exit()
group = int(open(pidfile).read())
p.send_signal(signal.SIGTERM)
code, out = finish(p, m, 8)
attrs = termios.tcgetattr(s)
check("term_exits_promptly", code == 128 + signal.SIGTERM, "code=%s" % code)
check("term_restores_terminal", attrs[3] & termios.ECHO and attrs[3] & termios.ICANON, "lflag=%x" % attrs[3])
time.sleep(0.3)
try:
    os.killpg(group, 0); gone = False
except OSError:
    gone = True
check("term_ends_the_command_group", gone, "group %d still there" % group)

def stubborn(name, closes_terminal, hang_up_first):
    """CMD ignores HUP and TERM; stopping the relay must still end it and reap it."""
    pidfile = os.path.join(t, name + ".pid")
    shut = "exec 0<&- 1>&- 2>&-; " if closes_terminal else ""
    p, m, s = start(["sh", "-c", "trap '' HUP TERM; echo $$ > %s; %ssleep 30" % (pidfile, shut)])
    end = time.time() + 5
    while not os.path.exists(pidfile) and time.time() < end:
        time.sleep(0.05)
    time.sleep(0.5)
    if hang_up_first:
        os.close(m); os.close(s); time.sleep(0.3)
    p.send_signal(signal.SIGTERM)
    try:
        code = p.wait(5)
    except subprocess.TimeoutExpired:
        p.kill(); p.wait(); code = None
    time.sleep(0.3)
    group = int(open(pidfile).read()) if os.path.exists(pidfile) else 0
    try:
        os.killpg(group, 0); alive = True
    except OSError:
        alive = False
    if alive:
        os.killpg(group, signal.SIGKILL)
    check(name, code == 128 + signal.SIGTERM and not alive, "code=%s command alive=%s" % (code, alive))
stubborn("term_after_terminal_hung_up", False, True)
stubborn("term_while_waiting_for_quiet_command", True, False)

# 8. CMD's terminal starts with this terminal's settings, such as Ctrl-H for erase.
code, out = finish(*start(["stty", "-a"], erase=b"\x08")[:2])
check("terminal_settings_carried_over", "erase = ^H" in out, out[:300])
PEOF
)
while read -r verdict name rest; do
  case $verdict in PASS) ok "$name" ;; FAIL) bad "${name%:}" "$rest" ;; *) bad harness "$verdict $name $rest" ;; esac
done <<<"$results"
done_tests
