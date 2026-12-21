#!/usr/bin/env python3
"""Interactive checks for an applied home.

Drives tmux, vim and zsh through a real pseudo-terminal (rendered with pyte)
and checks what a user would see and get: key bindings, what keystrokes do,
the tmux status bar, and the zsh prompt (prezto + Powerlevel10k).

    tests/interactive.py [--only SECTION[,SECTION...]]

Sections: tmux-bindings, status-bar, tmux-keys, vim, zsh (default: all).
Needs python3 + pyte, and tmux, vim, zsh, git, tig with plugins installed.

Never touches the caller's tmux server: every tmux call runs with a private
TMUX_TMPDIR and without $TMUX.
"""
import argparse
import fcntl
import getpass
import glob
import os
import pty
import re
import select
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import termios
import time
import traceback

import pyte

COLS, ROWS = 120, 30
HOME = os.path.expanduser("~")
TMUX_CONF = os.path.join(HOME, ".tmux.conf")
PREFIX = b"\x13"  # C-s
COLOUR35 = "00af5f"

failures = 0


# ----------------------------------------------------------------- reporting
def ok(msg):
    print(f"ok    {msg}", flush=True)


def fail(msg, detail=None):
    global failures
    failures += 1
    print(f"FAIL  {msg}", flush=True)
    if detail:
        print("      " + str(detail).rstrip().replace("\n", "\n      "), flush=True)


def check(cond, msg, detail=None):
    if cond:
        ok(msg)
    else:
        fail(msg, detail)
    return bool(cond)


def wait_for(fn, timeout=10.0, interval=0.1):
    """Poll fn() until it returns something truthy or the timeout passes."""
    end = time.time() + timeout
    while True:
        try:
            value = fn()
        except Exception:  # state not ready yet (pane gone, file missing...)
            value = None
        if value or time.time() > end:
            return value
        time.sleep(interval)


# ------------------------------------------------------------------- sandbox
class Sandbox:
    """Private tmux socket dir, stub clipboard/opener commands, and cleanup."""

    def __init__(self):
        self.dir = tempfile.mkdtemp(prefix="dotenv-it-")
        self.stubs = os.path.join(self.dir, "stubs")
        self.log = os.path.join(self.dir, "log")
        os.makedirs(self.stubs)
        os.makedirs(self.log)
        for name in ("pbcopy", "wl-copy", "xclip", "xsel"):
            self._stub(name, f'cat > "{self.log}/clipboard"')
        for name in ("open", "xdg-open"):
            self._stub(name, f'printf "%s\\n" "$1" > "{self.log}/opened"')
        env = dict(os.environ)
        # TMUX_PLUGIN_MANAGER_PATH leaks in from a TPM-managed tmux the tests may
        # run under; TPM would then use that home's plugins instead of this one.
        for var in ("TMUX", "TMUX_PANE", "TMUX_PLUGIN_MANAGER_PATH"):
            env.pop(var, None)
        env.update(TMUX_TMPDIR=self.dir, TERM="xterm-256color", SHELL="/bin/sh",
                   DOTENV_NO_AUTO_TMUX="1")
        if not any("UTF-8" in env.get(v, "").upper() for v in ("LC_ALL", "LC_CTYPE", "LANG")):
            env["LANG"] = "C.UTF-8"
        env["PATH"] = os.pathsep.join(
            [self.stubs, os.path.join(HOME, ".local", "bin"), env.get("PATH", "")])
        self.env = env
        self.terms = []

    def _stub(self, name, body):
        path = os.path.join(self.stubs, name)
        with open(path, "w") as f:
            f.write(f"#!/bin/sh\n{body}\n")
        os.chmod(path, 0o755)

    def logged(self, name):
        try:
            with open(os.path.join(self.log, name)) as f:
                return f.read()
        except OSError:
            return ""

    def tmux(self, *args):
        return subprocess.run(["tmux", *args], env=self.env, capture_output=True,
                              text=True, timeout=30)

    def out(self, *args):
        return self.tmux(*args).stdout.strip()

    def start(self, session, *cmd, cwd=None):
        """Start a detached server with the user's config."""
        args = ["-f", TMUX_CONF, "new-session", "-d", "-s", session,
                "-x", str(COLS), "-y", str(ROWS - 1)]
        if cwd:
            args += ["-c", cwd]
        r = self.tmux(*args, *cmd)
        if r.returncode != 0:
            raise RuntimeError(f"tmux new-session failed: {r.stderr}")

    def term(self, argv, env=None, cwd=None):
        t = Term(argv, env or self.env, cwd)
        self.terms.append(t)
        return t

    def cleanup(self):
        for t in self.terms:
            t.close()
        self.tmux("kill-server")
        shutil.rmtree(self.dir, ignore_errors=True)


# ---------------------------------------------------------------- terminal
class _Screen(pyte.Screen):
    """A pyte screen that answers terminal queries (cursor position, DA)."""

    def __init__(self, cols, rows, fd):
        super().__init__(cols, rows)
        self._fd = fd

    def write_process_input(self, data):
        try:
            os.write(self._fd, data.encode())
        except OSError:
            pass

    def report_device_status(self, mode, **kwargs):
        # Newer tmux (3.6, as on Homebrew) sends private status queries such as
        # CSI ? 996 n (colour scheme). pyte 0.8 passes private=True, which its
        # own handler does not accept. There is nothing to answer for those.
        if kwargs.get("private"):
            return
        super().report_device_status(mode)


class Term:
    """A program running in a COLS x ROWS pty, rendered with pyte."""

    def __init__(self, argv, env, cwd=None):
        pid, fd = pty.fork()
        if pid == 0:
            try:
                fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLS, 0, 0))
                if cwd:
                    os.chdir(cwd)
                os.execvpe(argv[0], argv, env)
            finally:
                os._exit(127)
        self.pid, self.fd = pid, fd
        self.screen = _Screen(COLS, ROWS, fd)
        self.stream = pyte.ByteStream(self.screen)

    def pump(self, timeout=0.05):
        while True:
            ready, _, _ = select.select([self.fd], [], [], timeout)
            if not ready:
                return
            try:
                data = os.read(self.fd, 65536)
            except OSError:
                return
            if not data:
                return
            try:
                self.stream.feed(data)
            except Exception:  # noqa: BLE001
                # pyte's parser is a generator, so one sequence it cannot
                # dispatch would stop all later rendering: start a new parser
                # on the same screen and carry on.
                self.stream = pyte.ByteStream(self.screen)
            timeout = 0.01

    def send(self, data, settle=0.3):
        os.write(self.fd, data)
        end = time.time() + settle
        while time.time() < end:
            self.pump(0.05)

    def rows(self):
        self.pump()
        return list(self.screen.display)

    def text(self):
        return "\n".join(self.rows())

    def wait_text(self, pattern, timeout=15):
        return wait_for(lambda: re.search(pattern, self.text()), timeout)

    def cells(self, row, text):
        """Cells of the first occurrence of text in a screen row, or None."""
        line = self.screen.buffer[row]
        chars = "".join(line[x].data for x in range(COLS))
        col = chars.find(text)
        return [line[x] for x in range(col, col + len(text))] if col >= 0 else None

    def close(self):
        for sig in (signal.SIGHUP, signal.SIGKILL):
            try:
                os.kill(self.pid, sig)
            except ProcessLookupError:
                break
            if wait_for(lambda: os.waitpid(self.pid, os.WNOHANG)[0] != 0, 2):
                break
        try:
            os.close(self.fd)
        except OSError:
            pass


def make_repo(parent):
    """A git repo with one tracked file and a GitHub-style ssh remote."""
    repo = os.path.join(parent, "repo")
    os.makedirs(repo)
    git = ["git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@example.com"]
    subprocess.run(git + ["init", "-q"], check=True)
    with open(os.path.join(repo, "hello.txt"), "w") as f:
        f.write("hello\n")
    subprocess.run(git + ["add", "hello.txt"], check=True)
    subprocess.run(git + ["commit", "-qm", "init"], check=True)
    subprocess.run(git + ["remote", "add", "origin", "git@github.com:HugoLafleur/dotenv.git"],
                   check=True)
    return repo


# ------------------------------------------------------- A. tmux bindings
FORBIDDEN = [r"fzf --", r"\| fzf\b", r"git ls-files", r"\bacs\b", r"bssh", r"op item", r"\baz\b", r"wttr",
             r"sk8s", r"pbrun", r"\bmle\b", r"prom\.apps", r"pbpaste", r"__find_in_files",
             r"sh_functions", r"sh_aliases", r"git branch", r"pbcopy"]

PRESENT = [
    ("prefix", "C-s", "send-prefix"),
    ("prefix", "r", "source-file"),
    ("prefix", "C-b", "tat && exit"),
    ("prefix", "-", "split-window -v"),
    ("prefix", "=", "split-window -h"),
    ("prefix", "c", "new-window"),
    ("prefix", "b", "break-pane"),
    ("prefix", "N", "new-session"),
    ("prefix", "d", "detach-client"),
    ("prefix", "k", "clear"),
    ("prefix", "i", "synchronize-panes"),
    ("prefix", "o", "git-open"),
    ("prefix", "C-\\", "copy-mode"),
    ("root", "C-d", "send-keys"),
    ("root", "S-Left", "resize-pane -L 2"),
    ("root", "S-Right", "resize-pane -R 2"),
    ("root", "S-Down", "resize-pane -D 1"),
    ("root", "S-Up", "resize-pane -U 1"),
    ("root", "C-S-Left", "resize-pane -L 10"),
    ("root", "C-S-Right", "resize-pane -R 10"),
    ("root", "C-S-Down", "resize-pane -D 5"),
    ("root", "C-S-Up", "resize-pane -U 5"),
    ("root", "C-f", "resize-pane -Z"),
    ("root", "C-\\", "copy-mode"),
    ("root", "C-t", "tig"),
    ("root", "C-Left", "select-pane -L"),
    ("root", "C-Down", "select-pane -D"),
    ("root", "C-Up", "select-pane -U"),
    ("root", "C-Right", "select-pane -R"),
    ("root", "C-h", "select-pane -L"),
    ("root", "C-j", "select-pane -D"),
    ("root", "C-k", "select-pane -U"),
    ("root", "C-l", "select-pane -R"),
    ("copy-mode-vi", "v", "begin-selection"),
    ("copy-mode-vi", "y", "copy-pipe-and-cancel"),
    ("copy-mode-vi", "Enter", "copy-pipe-and-cancel"),
    ("copy-mode-vi", "C-Left", "select-pane -L"),
    ("copy-mode-vi", "C-Down", "select-pane -D"),
    ("copy-mode-vi", "C-Up", "select-pane -U"),
    ("copy-mode-vi", "C-Right", "select-pane -R"),
]


def list_keys(sb):
    table = {}
    for line in sb.out("list-keys").splitlines():
        m = re.match(r"bind-key\s+(?:-r\s+)?-T\s+(\S+)\s+(\S+)\s+(.*)$", line)
        if m:
            key = m.group(2).replace("\\\\", "\\")
            table[(m.group(1), key)] = m.group(3)
    return table


def section_tmux_bindings(sb):
    sb.start("bindings")
    keys = list_keys(sb)
    for table, key, want in PRESENT:
        got = keys.get((table, key))
        check(got is not None and want in got, f"{table} {key} -> {want}", got or "(not bound)")
    check(("prefix", "z") not in keys, "prefix z is unbound", keys.get(("prefix", "z")))
    check(("root", "C-g") not in keys, "root C-g is unbound", keys.get(("root", "C-g")))
    leftovers = [f"{t} {k}: {c}" for (t, k), c in keys.items()
                 if any(re.search(p, c) for p in FORBIDDEN)]
    check(not leftovers, "no binding runs removed work tooling", "\n".join(leftovers))

    for args, want in [(("-gv", "prefix"), "C-s"), (("-gv", "base-index"), "1"),
                       (("-gv", "renumber-windows"), "on"),
                       (("-gv", "default-terminal"), "screen-256color"),
                       (("-gwv", "mode-keys"), "vi")]:
        got = sb.out("show", *args)
        check(got == want, f"option {args[-1]} = {want}", f"got {got!r}")


# ---------------------------------------------------------- B. status bar
def conf_value(name):
    """The quoted value of `set -g NAME "..."` in ~/.tmux.conf."""
    with open(TMUX_CONF, encoding="utf-8") as f:
        for line in f:
            m = re.match(rf'\s*set(?:-option)?\s+-g\s+{name}\s+"(.*)"\s*$', line)
            if m:
                return m.group(1)
    return None


CONTINUUM_HOOK = "#(%s)" % os.path.join(HOME, ".tmux/plugins/tmux-continuum/scripts/"
                                                 "continuum_save.sh")


def other_tmux_processes(sb):
    """This user's tmux processes that are not the sandbox server or its clients.

    tmux-continuum counts these the same way, and leaves auto-save off when it
    finds another server (e.g. when the tests run on a machine using tmux)."""
    ours = {sb.out("display", "-p", "#{pid}")}
    ours |= set(sb.out("list-clients", "-F", "#{client_pid}").split())
    ps = subprocess.run(["ps", "-u", str(os.getuid()), "-o", "pid=,command="],
                        capture_output=True, text=True).stdout
    procs = [line.strip().split(None, 1) for line in ps.splitlines() if line.strip()]
    return [cmd for pid, *rest in procs for cmd in rest
            if cmd.startswith("tmux") and pid not in ours]


def section_status_bar(sb):
    sb.start("probe")
    for name in ("status-left", "status-right"):
        want, got = conf_value(name), sb.tmux("show", "-gv", name).stdout.rstrip("\n")
        if name == "status-right" and got.startswith(CONTINUUM_HOOK):
            got = got[len(CONTINUUM_HOOK):]  # checked in the auto-save part below
        check(want is not None and got == want,
              f"{name} is the custom one from ~/.tmux.conf (not the theme's)",
              f"want {want!r}\ngot  {got!r}")
    theme_left = sb.out("show", "-gv", "@theme-status-left")
    check(theme_left, "themepack loaded (@theme-status-left is set)", theme_left)
    style = sb.out("show", "-gv", "status-style")
    check("colour" in style, "themepack loaded (status-style uses theme colours)", style)
    sb.tmux("kill-server")

    term = sb.term(["tmux", "-f", TMUX_CONF, "new-session", "-s", "smoke"], cwd=HOME)
    user = getpass.getuser()
    # #(whoami) is a job: its output appears a moment after the first draw.
    row = wait_for(lambda: (lambda r: r if "smoke" in r and user in r
                            and re.search(r"\d\d:\d\d:\d\d", r)
                            else None)(term.rows()[-1]), 20)
    row = row or term.rows()[-1]
    check("smoke" in row, "status bar shows the session name", row)
    check(user in row, f"status bar shows whoami ({user})", row)
    check("1:0" in row, "status bar shows window:pane 1:0 (windows from 1, panes from 0)", row)
    check(re.search(r"\d\d:\d\d:\d\d", row), "status bar shows the time HH:MM:SS", row)
    check(re.search(r"\d\d-[A-Z][a-z]{2}-\d\d", row), "status bar shows the date DD-Mon-YY", row)
    host = socket.gethostname().split(".")[0]
    check(host not in row, f"status bar has no hostname segment ({host}): theme's right side",
          row)
    check("\ue0b4" in row and "\ue0b6" in row,
          "status bar uses the custom round separators (U+E0B4, U+E0B6)", ascii(row))
    check("\ue0b0" not in row and "\ue0b2" not in row,
          "status bar has none of the theme's arrow separators (U+E0B0, U+E0B2)", ascii(row))
    cells = term.cells(ROWS - 1, "smoke")
    bg = cells[0].bg if cells else None
    check(bg == COLOUR35, "session segment background is colour35 (#00af5f)", f"bg={bg}")

    # tmux-continuum: its save call must survive the custom status-right, and
    # a due save must write a resurrect file (into a scratch dir, not ~).
    others = other_tmux_processes(sb)
    if others:
        print(f"skip  continuum auto-save: another tmux server is running "
              f"({len(others)} other tmux processes), so continuum leaves it off")
        return
    right = sb.tmux("show", "-gv", "status-right").stdout
    hooked = check(right.startswith(CONTINUUM_HOOK),
                   "continuum auto-save call is in status-right", right[:160])
    if not hooked:
        return
    save_dir = os.path.join(sb.dir, "resurrect")
    sb.tmux("set", "-g", "@resurrect-dir", save_dir)
    sb.tmux("set", "-g", "@continuum-save-last-timestamp", "0")  # a save is due
    client = (sb.out("list-clients", "-F", "#{client_name}").split() or [""])[0]

    def saved():
        # Redraw this client's status line, which runs the #(...) call. Keep
        # reading the terminal: once its buffer is full, tmux stops redrawing.
        sb.tmux("refresh-client", "-S", "-t", client)
        term.pump(0.2)
        return glob.glob(os.path.join(save_dir, "tmux_resurrect_*.txt"))
    files = wait_for(saved, 40, interval=1.0)
    detail = None
    if not files:
        # Say where it stopped: did the status line run continuum (it updates
        # the timestamp when it saves), and does running the call directly save?
        ts = sb.out("show", "-gqv", "@continuum-save-last-timestamp")
        script = sb.out("show", "-gqv", "@resurrect-save-script-path")
        sb.tmux("set", "-g", "@continuum-save-last-timestamp", "0")
        direct = subprocess.run(["bash", "-x", CONTINUUM_HOOK[2:-1]], env=sb.env,
                                capture_output=True, text=True, timeout=60)
        after = wait_for(lambda: glob.glob(os.path.join(save_dir, "tmux_resurrect_*.txt")),
                         15, interval=1.0)
        # Does this tmux run #(...) calls in status-right at all, and redraw?
        probe = os.path.join(sb.dir, "job.log")
        settings = {o: sb.out("show", "-gv", o) for o in
                    ("status", "status-interval", "status-right-length")}
        flags = sb.out("list-clients", "-F", "#{client_name} #{client_flags} "
                       "#{client_termname} #{client_width}x#{client_height}")
        old_right = sb.tmux("show", "-gv", "status-right").stdout.rstrip("\n")
        sb.tmux("set", "-g", "status-right", f"#(date +%s >> {probe})%H:%M:%S")
        wait_for(lambda: (sb.tmux("refresh-client", "-S", "-t", client), term.pump(0.2))
                 and False, 20, interval=1.0)
        job_runs = open(probe).read().count("\n") if os.path.exists(probe) else 0
        row = term.rows()[-1].strip()[-30:]
        sb.tmux("set", "-g", "status-right", old_right)
        detail = (f"{sb.out('-V')}; timestamp after waiting={ts!r} (0: the status line "
                  f"never ran a due save); save script={script!r}; direct run "
                  f"rc={direct.returncode}, saved={bool(after)}\n"
                  f"probe: a plain #(date) in status-right ran {job_runs} times in 20 s; "
                  f"{settings}; clients: {flags}; status row ends {row!r}\n"
                  + "\n".join(direct.stderr.splitlines()[-12:]))
    check(files, "continuum auto-save writes a tmux-resurrect save file", detail)


# ---------------------------------------------------------- C. tmux keys
def section_tmux_keys(sb):
    repo = make_repo(sb.dir)
    term = sb.term(["tmux", "-f", TMUX_CONF, "new-session", "-s", "keys", "-c", repo], cwd=repo)
    if not check(wait_for(lambda: sb.out("list-clients"), 15), "tmux client attached"):
        return

    def disp(fmt, target="keys:"):
        return sb.out("display", "-p", "-t", target, fmt)

    def panes(fmt, target="keys:"):
        return sb.out("list-panes", "-t", target, "-F", fmt).splitlines()

    term.send(PREFIX + b"=")
    check(wait_for(lambda: disp("#{window_panes}") == "2"), "prefix = splits the window")
    check(len(set(panes("#{pane_left}"))) == 2, "prefix = splits side by side", panes("#{pane_left}"))
    term.send(PREFIX + b"-")
    check(wait_for(lambda: disp("#{window_panes}") == "3"), "prefix - splits the pane")
    check(len(set(panes("#{pane_top}"))) == 2, "prefix - splits top/bottom", panes("#{pane_top}"))

    term.send(PREFIX + b"c")
    windows = wait_for(lambda: (lambda w: w if "2" in w else None)(
        sb.out("list-windows", "-t", "keys", "-F", "#{window_index}").split()))
    check(windows == ["1", "2"], "prefix c opens window 2 (base-index 1)", windows)

    term.send(PREFIX + b"=")
    wait_for(lambda: disp("#{window_panes}") == "2")
    term.send(b"\x06")
    check(wait_for(lambda: disp("#{window_zoomed_flag}") == "1"), "C-f zooms the pane")
    term.send(b"\x06")
    check(wait_for(lambda: disp("#{window_zoomed_flag}") == "0"), "C-f unzooms the pane")

    sb.tmux("select-pane", "-t", "keys:", "-L")
    before = int(disp("#{pane_width}"))
    term.send(b"\x1b[1;2C")
    check(wait_for(lambda: int(disp("#{pane_width}")) == before + 2), "S-Right widens the pane by 2",
          f"{before} -> {disp('#{pane_width}')}")

    term.send(PREFIX + b"i")
    check(wait_for(lambda: sb.out("show-window-options", "-t", "keys:", "-v",
                                  "synchronize-panes") == "on"), "prefix i turns sync on")
    term.send(PREFIX + b"i")
    check(wait_for(lambda: sb.out("show-window-options", "-t", "keys:", "-v",
                                  "synchronize-panes") in ("off", "")), "prefix i turns sync off")

    sb.tmux("send-keys", "-t", "keys:", "clear; printf 'COPY%s\\n' ME", "Enter")
    wait_for(lambda: "COPYME" in sb.out("capture-pane", "-p", "-t", "keys:"))
    term.send(b"\x1c")
    check(wait_for(lambda: disp("#{pane_in_mode}") == "1"), "C-\\ enters copy mode")
    # Wait for the search prompt before typing: tmux opens it asynchronously, and
    # keys sent before it exists are handled as copy-mode keys.
    term.send(b"?")
    wait_for(lambda: "(search up)" in term.rows()[-1], 5)
    term.send(b"COPYME\r")
    wait_for(lambda: "(search up)" not in term.rows()[-1], 5)
    term.send(b"v")
    term.send(b"e")
    term.send(b"y")
    clip = wait_for(lambda: sb.logged("clipboard").strip(), 5)
    check(clip == "COPYME", "copy mode v/e/y sends the selection to the clipboard", repr(clip))
    check(wait_for(lambda: disp("#{pane_in_mode}") == "0"), "y leaves copy mode")

    term.send(PREFIX + b"r")
    check(wait_for(lambda: "reloaded" in sb.out("show-messages")), "prefix r reloads the config",
          sb.out("show-messages")[-300:])

    sb.tmux("new-window", "-t", "keys:", "cat")
    term.send(PREFIX + b"\x02")
    check(wait_for(lambda: "tat && exit" in sb.out("capture-pane", "-p", "-t", "keys:")),
          "prefix C-b types 'tat && exit'")
    sb.tmux("kill-window", "-t", "keys:")

    sb.tmux("new-window", "-t", "keys:", "-c", repo)
    term.send(PREFIX + b"o")
    opened = wait_for(lambda: sb.logged("opened").strip(), 10)
    check(opened == "https://github.com/HugoLafleur/dotenv",
          "prefix o opens the repo's web page (git-open)", repr(opened))

    # tig runs under the binding's `sh -c "git status && tig"`, so tmux reports the
    # pane's command as sh: look for tig's main view on screen instead.
    term.send(b"\x14")

    def tig_visible():
        if disp("#{window_panes}") != "2":
            return False
        return any(re.search(r"\[main\]", sb.out("capture-pane", "-p", "-t", p))
                   for p in panes("#{pane_id}"))
    check(wait_for(tig_visible, 10), "C-t opens tig in a split",
          [sb.out("capture-pane", "-p", "-t", p)[-200:] for p in panes("#{pane_id}")])
    sb.tmux("kill-window", "-t", "keys:")

    # vim-aware navigation: vim (two vim windows) on the left, a shell on the right
    sb.tmux("new-window", "-t", "keys:", "-n", "nav", "-c", repo,
            "vim -u ~/.vimrc -O hello.txt other.txt")
    vim_pane = disp("#{pane_id}", "keys:nav")
    vimstate = os.path.join(sb.dir, "winnr")

    def vim_winnr():
        if os.path.exists(vimstate):
            os.remove(vimstate)
        sb.tmux("send-keys", "-t", vim_pane, "Escape")
        sb.tmux("send-keys", "-t", vim_pane, "-l", f":call writefile([winnr()], '{vimstate}')")
        sb.tmux("send-keys", "-t", vim_pane, "Enter")
        return wait_for(lambda: open(vimstate).read().strip(), 5)

    wait_for(lambda: "hello" in sb.out("capture-pane", "-p", "-t", vim_pane), 10)
    sb.tmux("split-window", "-h", "-d", "-t", vim_pane)
    sb.tmux("select-pane", "-t", vim_pane)
    start = vim_winnr()
    term.send(b"\x1b[1;5C")
    after = vim_winnr()
    check(start and after and int(after) == int(start) + 1,
          "C-Right inside vim moves to the next vim window", f"winnr {start} -> {after}")
    term.send(b"\x1b[1;5C")
    moved = check(wait_for(lambda: disp("#{pane_id}", "keys:nav") != vim_pane, 5),
                  "C-Right at vim's right edge moves to the tmux pane")
    if moved:
        term.send(b"\x1b[1;5D")
        check(wait_for(lambda: disp("#{pane_id}", "keys:nav") == vim_pane, 5),
              "C-Left from the shell pane moves back into vim")
    else:
        fail("C-Left from the shell pane moves back into vim (not in the shell pane)")


# ------------------------------------------------------------------ D. vim
VIM_MAPS = [
    ("<C-N>", "NERDTreeToggle"),
    ("<C-P>", "'sink': 'e'"),
    ("<C-O>", "'sink': 'tabedit'"),
    ("<C-Q>", "tabprevious"),
    ("<C-E>", "tabnext"),
    ("<Space>-", "wincmd _"),
    ("<Space>=", "wincmd ="),
    ("<Space><CR>", "VtrSendFile"),
    ("<C-H>", "TmuxNavigateLeft"),
    ("<C-J>", "TmuxNavigateDown"),
    ("<C-K>", "TmuxNavigateUp"),
    ("<C-L>", "TmuxNavigateRight"),
]


def section_vim(sb):
    out = os.path.join(sb.dir, "vim.out")
    subprocess.run(
        ["vim", "-Es", "-u", os.path.join(HOME, ".vimrc"), "-i", "NONE",
         "-c", f"redir! > {out}",
         "-c", "silent map",
         "-c", "silent set number? tabstop? shiftwidth? expandtab? autoindent? hlsearch?"
               " splitbelow? splitright?",
         "-c", "silent echo 'colors=' . get(g:, 'colors_name', '')",
         "-c", "redir END", "-c", "qa!"],
        env=sb.env, stdin=subprocess.DEVNULL, capture_output=True, timeout=30)
    text = open(out).read() if os.path.exists(out) else ""
    lines = text.splitlines()
    for lhs, rhs in VIM_MAPS:
        hit = [ln for ln in lines if re.search(rf"(^|\s){re.escape(lhs)}\s", ln) and rhs in ln]
        check(hit, f"vim map {lhs} -> {rhs}")
    words = text.split()
    for opt in ("number", "tabstop=3", "shiftwidth=3", "expandtab", "autoindent", "hlsearch",
                "splitbelow", "splitright", "colors=monokai"):
        check(opt in words, f"vim option {opt}")

    repo = make_repo(sb.dir)
    sb.start("vim", "vim -u ~/.vimrc", cwd=repo)
    pane = sb.out("display", "-p", "-t", "vim:", "#{pane_id}")
    state = os.path.join(sb.dir, "vimstate")

    def capture():
        return sb.out("capture-pane", "-p", "-t", "vim:")

    def vim_eval(expr):
        if os.path.exists(state):
            os.remove(state)
        sb.tmux("send-keys", "-t", pane, "Escape")
        sb.tmux("send-keys", "-t", pane, "-l", f":call writefile([string({expr})], '{state}')")
        sb.tmux("send-keys", "-t", pane, "Enter")
        return wait_for(lambda: open(state).read().strip(), 5)

    check(wait_for(lambda: "Press ? for help" in capture(), 15), "NERDTree opens when vim starts",
          capture())
    sb.tmux("send-keys", "-t", pane, "C-n")
    check(wait_for(lambda: "Press ? for help" not in capture(), 5), "C-n closes NERDTree", capture())

    sb.tmux("send-keys", "-t", pane, "C-p")
    check(wait_for(lambda: "hello.txt" in sb.out("capture-pane", "-p", "-t", "vim:"), 10),
          "C-p opens fzf listing the repo's files", capture())
    sb.tmux("send-keys", "-t", "vim:", "Enter")
    check(wait_for(lambda: vim_eval("expand('%:t')") == "'hello.txt'", 10),
          "Enter in fzf opens the file in vim", vim_eval("expand('%:t')"))

    sb.tmux("send-keys", "-t", pane, "C-o")
    wait_for(lambda: "hello.txt" in sb.out("capture-pane", "-p", "-t", "vim:"), 10)
    time.sleep(0.5)
    sb.tmux("send-keys", "-t", "vim:", "Enter")
    check(wait_for(lambda: vim_eval("tabpagenr('$')") == "2", 10), "C-o opens the file in a new tab",
          vim_eval("tabpagenr('$')"))
    sb.tmux("send-keys", "-t", pane, "C-q")
    check(wait_for(lambda: vim_eval("tabpagenr()") == "1", 5), "C-q goes to the previous tab")
    sb.tmux("send-keys", "-t", pane, "C-e")
    check(wait_for(lambda: vim_eval("tabpagenr()") == "2", 5), "C-e goes to the next tab")


# ------------------------------------------------------------------ E. zsh
PREZTO_MODULES = ["environment", "terminal", "editor", "history", "directory", "spectrum",
                  "utility", "completion", "history-substring-search", "prompt"]


def section_zsh(sb):
    if sys.platform != "darwin":
        print("skip  zsh: the zsh layer is macOS-only (Linux keeps its bash setup)")
        return
    zprezto = os.path.join(HOME, ".zprezto")
    check(os.path.isfile(os.path.join(zprezto, "init.zsh")), "prezto is installed (~/.zprezto)")
    check(os.path.isfile(os.path.join(zprezto, "modules/prompt/external/powerlevel10k/"
                                               "powerlevel10k.zsh-theme")),
          "prezto submodules are populated (powerlevel10k)")
    for name in ("zshenv", "zprofile", "zlogin", "zlogout"):
        link = os.path.join(HOME, "." + name)
        target = os.path.join(zprezto, "runcoms", name)
        check(os.path.islink(link) and os.path.realpath(link) == os.path.realpath(target),
              f"~/.{name} links to prezto's runcom")
    for name in (".zshrc", ".zpreztorc", ".p10k.zsh"):
        path = os.path.join(HOME, name)
        check(os.path.isfile(path) and not os.path.islink(path), f"~/{name} is a regular file")

    script = ("zstyle -s ':prezto:module:prompt' theme t; print theme=$t; "
              f"for m in {' '.join(PREZTO_MODULES)}; do "
              "zstyle -t \":prezto:module:$m\" loaded && print loaded=$m; done; "
              "(( $+functions[p10k] )) && print p10k=yes; "
              "print mode=$POWERLEVEL9K_MODE; bindkey '^R'")
    r = subprocess.run(["zsh", "-i", "-c", script], env=sb.env, cwd=HOME,
                       stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
    out = r.stdout
    check("theme=powerlevel10k" in out, "prezto prompt theme is powerlevel10k", out + r.stderr)
    for m in PREZTO_MODULES:
        check(f"loaded={m}" in out, f"prezto module {m} loaded")
    check("p10k=yes" in out, "powerlevel10k is loaded (p10k function exists)")
    check("mode=nerdfont-v3" in out, "~/.p10k.zsh is applied (POWERLEVEL9K_MODE=nerdfont-v3)")
    check("fzf-history-widget" in out, "C-r is bound to fzf history search", out[-200:])

    term = sb.term(["zsh", "-i"], cwd=HOME)
    wizard = r"configuration wizard|Does this look like|Install Meslo"
    prompt_row = wait_for(lambda: (lambda rows: rows[term.screen.cursor.y]
                                   if "~" in rows[term.screen.cursor.y] else None)(term.rows()), 40)
    text = term.text()
    check(prompt_row, "zsh shows a prompt with the ~ directory segment", text)
    check(not re.search(wizard, text), "p10k configuration wizard did not start", text)
    row = term.screen.cursor.y
    coloured = [c for c in term.screen.buffer[row].values() if c.bg not in ("default", None)]
    check(coloured, "prompt is drawn with p10k segment colours", text)
    term.send(b"cd /tmp\r", settle=1.0)
    check(wait_for(lambda: "/tmp" in term.rows()[term.screen.cursor.y], 10),
          "prompt directory segment follows cd (/tmp)", term.text())
    cache = os.environ.get("XDG_CACHE_HOME") or os.path.join(HOME, ".cache")
    check(glob.glob(os.path.join(cache, "p10k-instant-prompt-*.zsh")),
          "p10k instant-prompt cache was written")
    term.send(b"exit\r")

    # auto-tmux: an interactive zsh outside tmux attaches or creates a session
    autodir = os.path.join(sb.dir, "auto.dir")
    os.makedirs(autodir)
    env = dict(sb.env)
    env.pop("DOTENV_NO_AUTO_TMUX")
    sb.term(["zsh", "-i"], env=env, cwd=autodir)
    check(wait_for(lambda: "auto-dir" in sb.out("list-sessions", "-F", "#{session_name}"), 30),
          "zsh outside tmux starts a tmux session named after the directory (tat)",
          sb.out("list-sessions"))
    sb.tmux("kill-server")
    t = sb.term(["zsh", "-i"], cwd=autodir)
    wait_for(lambda: "auto.dir" in t.text(), 30)
    check(sb.tmux("list-sessions").returncode != 0, "DOTENV_NO_AUTO_TMUX=1 keeps zsh out of tmux",
          sb.out("list-sessions"))


SECTIONS = {
    "tmux-bindings": section_tmux_bindings,
    "status-bar": section_status_bar,
    "tmux-keys": section_tmux_keys,
    "vim": section_vim,
    "zsh": section_zsh,
}


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--only", default=",".join(SECTIONS),
                        help="comma-separated sections: " + ", ".join(SECTIONS))
    names = [n for n in parser.parse_args().only.split(",") if n]
    unknown = [n for n in names if n not in SECTIONS]
    if unknown:
        parser.error(f"unknown section(s): {', '.join(unknown)}")
    for name in names:
        print(f"== {name}", flush=True)
        sb = Sandbox()
        try:
            SECTIONS[name](sb)
        except Exception:
            fail(f"{name}: test crashed", traceback.format_exc())
        finally:
            sb.cleanup()
    print()
    print("interactive: all checks passed" if failures == 0
          else f"interactive: {failures} check(s) failed", flush=True)
    sys.exit(min(failures, 100))


if __name__ == "__main__":
    main()
