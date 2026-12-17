#!/usr/bin/python3 -I
"""logged.py LOG CMD...: run CMD on its own terminal, copy its output to LOG, exit with its code.

Like `script`, but the same on macOS and Linux, and CMD hears about every resize
(macOS `script` never passes one on, and panels resize a stage's window).
CMD starts as `sh -c 'exec "$@"'` would start it, so exit codes 126 and 127 and
scripts without a #! line behave as in a shell. Stopped by HUP, INT or TERM, it puts
this terminal back as it was, ends CMD and everything CMD started, and exits 128+signal.
"""
import fcntl
import os
import pty
import select
import signal
import sys
import termios
import time
import tty

LIMIT = 1 << 20          # bytes held for one direction before reading from that side pauses


class Stop(Exception):
    pass


def nonblocking(fd):
    flags = fcntl.fcntl(fd, fcntl.F_GETFL)
    fcntl.fcntl(fd, fcntl.F_SETFL, flags | os.O_NONBLOCK)
    return flags


def write_some(fd, buf):
    """Write what fd takes now and drop it from buf. False once fd is gone."""
    try:
        del buf[:os.write(fd, buf)]
    except BlockingIOError:
        pass
    except OSError:
        buf.clear()
        return False
    return True


def relay(fd, log):
    """Copy keys to CMD and CMD's output here and to the log, never blocking on either side."""
    to_cmd, to_out = bytearray(), bytearray()
    keys_open, cmd_open, out_open = True, True, True
    while cmd_open or to_out:
        if not out_open:
            to_out.clear()
            if not cmd_open:
                break
        r = ([fd] if cmd_open and len(to_out) < LIMIT else []) + ([0] if keys_open and len(to_cmd) < LIMIT else [])
        w = ([1] if to_out and out_open else []) + ([fd] if to_cmd and cmd_open else [])
        readable, writable, _ = select.select(r, w, [])
        if fd in readable:
            try:
                data = os.read(fd, 65536)
            except BlockingIOError:
                data = None
            except OSError:          # how Linux reports that CMD closed its terminal
                data = b""
            if data == b"":
                cmd_open = False
            elif data:
                log.write(data)
                to_out += data
        if 0 in readable:
            try:
                keys = os.read(0, 65536)
            except BlockingIOError:
                keys = None
            except OSError:
                keys = b""
            if keys == b"":
                keys_open = False    # no input here, such as </dev/null
            elif keys:
                to_cmd += keys
        if 1 in writable:
            out_open = write_some(1, to_out)
        if fd in writable:
            write_some(fd, to_cmd)   # if CMD's side is gone, its read side says so next


def end_group(pid):
    """Ask CMD and its children to stop, then make sure they have."""
    for sig in (signal.SIGHUP, signal.SIGTERM):
        try:
            os.killpg(pid, sig)
        except OSError:
            pass
    end = time.time() + 1
    while time.time() < end:
        if os.waitpid(pid, os.WNOHANG)[0]:
            break
        time.sleep(0.05)
    try:
        os.killpg(pid, signal.SIGKILL)
    except OSError:
        pass


def main():
    log, argv = open(sys.argv[1], "wb", buffering=0), sys.argv[2:]
    gate, opened = os.pipe()
    pid, fd = pty.fork()
    if pid == 0:
        try:
            os.close(opened)
            os.read(gate, 1)         # wait until the terminal has its real size
            os.close(gate)
            signal.signal(signal.SIGPIPE, signal.SIG_DFL)   # Python ignores these; CMD must not inherit that
            signal.signal(signal.SIGXFSZ, signal.SIG_DFL)
            os.execvp("sh", ["sh", "-c", 'exec "$@"', "sh", *argv])
        finally:
            os._exit(127)
    os.close(gate)

    def resize(*_):
        try:
            fcntl.ioctl(fd, termios.TIOCSWINSZ, fcntl.ioctl(0, termios.TIOCGWINSZ, b"\0" * 8))
        except OSError:
            pass
    signal.signal(signal.SIGWINCH, resize)
    resize()
    os.write(opened, b"go")
    os.close(opened)

    def stop(signum, _):
        raise Stop(signum)
    for sig in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, stop)

    saved, flags = None, {}
    stopped = None
    try:
        if os.isatty(0):
            saved = termios.tcgetattr(0)
            tty.setraw(0)
        nonblocking(fd)
        flags = {f: fcntl.fcntl(f, fcntl.F_GETFL) for f in (0, 1)}   # both first: they may be one terminal
        for f in (0, 1):
            nonblocking(f)
        relay(fd, log)
    except Stop as e:
        stopped = e.args[0]
    finally:
        for sig in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
            signal.signal(sig, signal.SIG_IGN)
        for f, old in reversed(list(flags.items())):
            fcntl.fcntl(f, fcntl.F_SETFL, old)
        if saved:
            termios.tcsetattr(0, termios.TCSAFLUSH, saved)
    if stopped:
        end_group(pid)
        try:
            os.waitpid(pid, 0)
        except ChildProcessError:
            pass
        return 128 + stopped
    _, status = os.waitpid(pid, 0)
    return os.WEXITSTATUS(status) if os.WIFEXITED(status) else 128 + os.WTERMSIG(status)


if __name__ == "__main__":
    sys.exit(main())
