#!/usr/bin/env python3
"""Run against a built PulseBar executable; touches only processes this test creates.

python3 Tests/NettopLifetime.py /path/to/PulseBar
Verifies real nettop frames, PTY stdin, EOF, helper TERM, child exit, bounded
    cleanup of a stopped child, and SIGKILL of parents owning the lifetime pipe.
"""
import json
import os
from pathlib import Path
import pty
import select
import signal
import subprocess
import sys
import tempfile
import time
import tty


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


def eventually(predicate, seconds=4):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if predicate():
            return True
        time.sleep(0.02)
    return predicate()


class SamplingParent:
    def __init__(self, binary, folder):
        self.master, slave = pty.openpty()
        tty.setraw(slave)
        read_end, self.writer = os.pipe()  # Python creates CLOEXEC descriptors.
        self.errors = open(folder / "stderr.txt", "wb")
        self.helper = subprocess.Popen([binary, "--nettop-helper"], stdin=read_end,
                                       stdout=slave, stderr=self.errors, close_fds=True)
        os.close(read_end)
        os.close(slave)
        self.child = None
        self.frames = b""
        end = time.monotonic() + 4
        while time.monotonic() < end:
            children = subprocess.run(["/usr/bin/pgrep", "-P", str(self.helper.pid)],
                                      capture_output=True, text=True).stdout.split()
            if children:
                assert len(children) == 1, children
                self.child = int(children[0])
                break
            assert self.helper.poll() is None, "helper exited before spawning nettop"
            time.sleep(0.02)
        assert self.child, "nettop child was not launched"
        end = time.monotonic() + 6
        while time.monotonic() < end:
            if select.select([self.master], [], [], 0.1)[0]:
                self.frames += os.read(self.master, 65536)
            if self.frames.count(b"bytes_in,bytes_out") >= 2:
                break
        (folder / "frames.csv").write_bytes(self.frames)
        assert self.frames.count(b"bytes_in,bytes_out") >= 2, "real nettop frames absent"
        descriptors = subprocess.check_output(
            ["/usr/sbin/lsof", "-nP", "-a", "-p", str(self.child), "-d", "0,1"], text=True)
        (folder / "descriptors.txt").write_text(descriptors)
        terminal_rows = [row for row in descriptors.splitlines() if "/dev/ttys" in row]
        assert len(terminal_rows) == 2, "nettop stdin/stdout must both be PTY descriptors"
        assert terminal_rows[0].split()[-1] == terminal_rows[1].split()[-1], "different PTYs"

    def eof(self):
        if self.writer is not None:
            os.close(self.writer)
            self.writer = None

    def wait(self):
        status = self.helper.wait(timeout=4)
        assert not alive(self.child), "nettop child was not reaped"
        return status

    def close(self):
        self.eof()
        if self.helper.poll() is None:
            try:
                self.helper.wait(timeout=4)
            except subprocess.TimeoutExpired:
                # Cleanup is limited to recorded children created by this test.
                if self.child and alive(self.child):
                    os.kill(self.child, signal.SIGKILL)
                self.helper.terminate()
                self.helper.wait(timeout=4)
        os.close(self.master)
        self.errors.close()


def supervisor(binary, folder):
    parent = SamplingParent(binary, folder)
    (folder / "ready.json").write_text(json.dumps({"helper": parent.helper.pid, "nettop": parent.child}))
    # This process alone owns the lifetime write end and PTY master.
    while True:
        if select.select([parent.master], [], [], 0.1)[0]:
            os.read(parent.master, 65536)


def run(binary):
    with tempfile.TemporaryDirectory(prefix="PulseBar-nettop-lifetime-") as path:
        root = Path(path)
        for name in ["EOF", "TERM", "child-exit", "stopped-child"]:
            folder = root / name
            folder.mkdir()
            parent = SamplingParent(binary, folder)
            try:
                print(f"PASS {name}: real CSV frames; nettop {parent.child} stdin/stdout share PTY", flush=True)
                start = time.monotonic()
                if name == "EOF":
                    parent.eof()  # Keep PTY master open to isolate lifetime EOF.
                elif name == "TERM":
                    parent.helper.terminate()
                elif name == "child-exit":
                    os.kill(parent.child, signal.SIGTERM)
                else:
                    os.kill(parent.child, signal.SIGSTOP)
                    assert eventually(lambda: subprocess.check_output(
                        ["/bin/ps", "-p", str(parent.child), "-o", "stat="], text=True).strip().startswith("T")), "child did not stop"
                    parent.eof()  # macOS may terminate a stopped child on TERM.
                status = parent.wait()
                assert status == (128 + signal.SIGTERM if name == "child-exit" else 0), status
                print(f"PASS {name}: helper and its nettop reaped in {time.monotonic()-start:.2f}s", flush=True)
            finally:
                parent.close()
        folder = root / "parent-SIGKILL"
        folder.mkdir()
        owner = subprocess.Popen([sys.executable, __file__, "--supervisor", binary, str(folder)])
        descendants = None
        try:
            assert eventually(lambda: (folder / "ready.json").exists(), 10), "supervisor not ready"
            descendants = json.loads((folder / "ready.json").read_text())
            start = time.monotonic()
            owner.kill()
            owner.wait(timeout=4)
            assert eventually(lambda: all(not alive(pid) for pid in descendants.values())), "orphaned child after parent SIGKILL"
            print(f"PASS parent-SIGKILL: real frames; helper {descendants['helper']} and nettop {descendants['nettop']} exited in {time.monotonic()-start:.2f}s", flush=True)
        finally:
            if owner.poll() is None:
                owner.terminate()
                owner.wait(timeout=4)
            if descendants:
                for pid in descendants.values():
                    if alive(pid):
                        os.kill(pid, signal.SIGKILL)
        # Exercise the actual Sampler's pipe setup, rather than only the equivalent
        # Python supervisor. This temporary CLI process never opens app windows.
        with open(root / "sampler.log", "wb") as output:
            app = subprocess.Popen([binary, "--diagnose"], stdout=output, stderr=output)
            helper = None
            nettop = None
            try:
                end = time.monotonic() + 4
                while time.monotonic() < end:
                    children = subprocess.run(["/usr/bin/pgrep", "-P", str(app.pid)], capture_output=True, text=True).stdout.split()
                    for pid in children:
                        arguments = subprocess.run(["/bin/ps", "-p", pid, "-o", "args="], capture_output=True, text=True).stdout
                        if "--nettop-helper" in arguments:
                            helper = int(pid)
                    if helper:
                        children = subprocess.run(["/usr/bin/pgrep", "-P", str(helper)], capture_output=True, text=True).stdout.split()
                        if children:
                            assert len(children) == 1
                            nettop = int(children[0])
                            break
                    time.sleep(0.02)
                assert helper and nettop, "actual Sampler did not launch helper and nettop"
                start = time.monotonic()
                app.kill()
                app.wait(timeout=4)
                assert eventually(lambda: not alive(helper) and not alive(nettop)), "actual Sampler left orphan processes"
                print(f"PASS actual-Sampler-SIGKILL: helper {helper} and nettop {nettop} exited in {time.monotonic()-start:.2f}s", flush=True)
            finally:
                if app.poll() is None:
                    app.terminate()
                    app.wait(timeout=4)
                for pid in [nettop, helper]:
                    if pid and alive(pid):
                        os.kill(pid, signal.SIGKILL)
    print("ALL NETTOP LIFETIME TESTS PASSED")


if __name__ == "__main__":
    if sys.argv[1] == "--supervisor":
        supervisor(sys.argv[2], Path(sys.argv[3]))
    else:
        run(str(Path(sys.argv[1]).resolve()))
