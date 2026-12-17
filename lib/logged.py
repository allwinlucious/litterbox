#!/usr/bin/python3 -I
"""logged.py LOG CMD...: run CMD on its own terminal, copy its output to LOG, exit with its code.

Like `script`, but the same on macOS and Linux, and CMD hears about every resize
(macOS `script` never passes one on, and panels resize a stage's window).
"""
import fcntl
import os
import pty
import select
import signal
import sys
import termios
import tty


def main():
    log, argv = open(sys.argv[1], "wb", buffering=0), sys.argv[2:]
    pid, fd = pty.fork()
    if pid == 0:
        try:
            os.execvp(argv[0], argv)
        except OSError as e:
            sys.stderr.write("%s: %s\n" % (argv[0], e.strerror))
            sys.stderr.flush()
        finally:
            os._exit(127)

    def resize(*_):
        try:
            fcntl.ioctl(fd, termios.TIOCSWINSZ, fcntl.ioctl(0, termios.TIOCGWINSZ, b"\0" * 8))
        except OSError:
            pass
    signal.signal(signal.SIGWINCH, resize)
    resize()
    inputs, saved = [fd, 0], None
    if os.isatty(0):
        saved = termios.tcgetattr(0)
        tty.setraw(0)
    try:
        while True:
            ready = select.select(inputs, [], [])[0]
            if fd in ready:
                try:
                    data = os.read(fd, 65536)
                except OSError:          # how Linux reports that CMD closed its terminal
                    data = b""
                if not data:
                    break
                log.write(data)
                os.write(1, data)
            if 0 in ready:
                keys = os.read(0, 4096)
                if keys:
                    os.write(fd, keys)
                else:
                    inputs.remove(0)     # no input here, such as </dev/null
    finally:
        if saved:
            termios.tcsetattr(0, termios.TCSAFLUSH, saved)
    _, status = os.waitpid(pid, 0)
    return os.WEXITSTATUS(status) if os.WIFEXITED(status) else 128 + os.WTERMSIG(status)


sys.exit(main())
