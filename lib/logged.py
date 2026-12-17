#!/usr/bin/python3 -I
"""logged.py LOG CMD...: run CMD on its own terminal, copy its output to LOG, exit with its code.

Like `script`, but the same on macOS and Linux, and CMD hears about every resize
(macOS `script` never passes one on, and panels resize a stage's window).
CMD starts as `sh -c 'exec "$@"'` would start it, so exit codes 126 and 127 and
scripts without a #! line behave as in a shell, and CMD's terminal starts with this
terminal's settings. Stopped by HUP, INT or TERM at any point, it puts this terminal
back as it was, ends CMD's process group, and exits 128+signal.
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
    """Copy keys to CMD and CMD's output here and to the log, never blocking on either side.
    Returns why the log stopped being written, if it did; the stage goes on regardless."""
    to_cmd, to_out = bytearray(), bytearray()
    log_error = None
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
                if log_error is None:
                    try:
                        log.write(data)
                    except OSError as e:
                        log_error = e.strerror or str(e)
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
    return log_error


def end_group(pid):
    """Ask CMD's process group to stop, make sure it has, and reap CMD.
    Processes that CMD moved to a group of their own are not followed."""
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
    try:
        os.waitpid(pid, 0)
    except ChildProcessError:
        pass


def main():
    log, argv = open(sys.argv[1], "wb", buffering=0), sys.argv[2:]
    stops = (signal.SIGHUP, signal.SIGINT, signal.SIGTERM)

    def stop(signum, _):
        raise Stop(signum)
    for sig in stops:                # from before CMD can start until it has been reaped
        signal.signal(sig, stop)
    gate, opened = os.pipe()
    signal.pthread_sigmask(signal.SIG_BLOCK, stops)   # a stop waits until there is a CMD to clean up after
    pid, fd = pty.fork()
    if pid == 0:
        try:
            for sig in stops:
                signal.signal(sig, signal.SIG_DFL)
            signal.pthread_sigmask(signal.SIG_UNBLOCK, stops)
            os.close(opened)
            if os.read(gate, 2) != b"go":   # the parent gave up before CMD was to start
                os._exit(1)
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
    saved, flags, stopped, status, log_error = None, {}, None, None, None
    try:
        signal.pthread_sigmask(signal.SIG_UNBLOCK, stops)
        signal.signal(signal.SIGWINCH, resize)
        resize()
        if os.isatty(0):
            saved = termios.tcgetattr(0)
            try:                     # CMD starts with this terminal's settings (erase key, echo...)
                termios.tcsetattr(fd, termios.TCSANOW, saved)
            except termios.error:
                pass
        os.write(opened, b"go")
        os.close(opened)
        try:
            if saved:
                tty.setraw(0)
            nonblocking(fd)
            flags = {f: fcntl.fcntl(f, fcntl.F_GETFL) for f in (0, 1)}   # both first: they may be one terminal
            for f in (0, 1):
                nonblocking(f)
            log_error = relay(fd, log)
        finally:
            signal.pthread_sigmask(signal.SIG_BLOCK, stops)   # a stop now waits until this terminal is back
            restore(saved, flags)
            signal.pthread_sigmask(signal.SIG_UNBLOCK, stops)
        _, status = os.waitpid(pid, 0)   # CMD may live on after closing its terminal; a stop still ends it
    except Stop as e:
        stopped = e.args[0]
    except BaseException:            # whatever went wrong here, CMD must not outlive it
        for sig in stops:
            signal.signal(sig, signal.SIG_IGN)
        restore(saved, flags)
        end_group(pid)
        raise
    for sig in stops:
        signal.signal(sig, signal.SIG_IGN)
    if log_error:
        sys.stderr.write("\r\nlogged.py: could not write the log (%s); later output is only on this screen\r\n" % log_error)
    if stopped:
        restore(saved, flags)
        end_group(pid)
        return 128 + stopped
    return os.WEXITSTATUS(status) if os.WIFEXITED(status) else 128 + os.WTERMSIG(status)


def restore(saved, flags):
    """Put this terminal back as it was. It may be gone already: that must not stop the rest."""
    for f, old in reversed(list(flags.items())):
        try:
            fcntl.fcntl(f, fcntl.F_SETFL, old)
        except OSError:
            pass
    if saved:
        try:
            termios.tcsetattr(0, termios.TCSAFLUSH, saved)
        except (termios.error, OSError):
            pass


if __name__ == "__main__":
    sys.exit(main())
