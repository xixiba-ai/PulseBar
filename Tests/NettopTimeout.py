#!/usr/bin/env python3
"""Exercise the exact helper cleanup code against a fixture ignoring SIGTERM.

Only the executable path in a temporary copy of NettopHelper.swift is replaced;
production code receives no test hooks or alternative executable arguments.
"""
import os
from pathlib import Path
import pty
import select
import subprocess
import tempfile
import time
import tty


with tempfile.TemporaryDirectory(prefix="PulseBar-nettop-timeout-") as path:
    folder = Path(path)
    fixture = folder / "child"
    (folder / "child.c").write_text("""
#include <signal.h>
#include <unistd.h>
int main(void) {
    signal(SIGTERM, SIG_IGN);
    write(1, "READY\\n", 6);
    for (;;) pause();
}
""")
    subprocess.run(["xcrun", "clang", str(folder / "child.c"), "-o", str(fixture)], check=True)
    source = Path(__file__).resolve().parents[1] / "Sources" / "NettopHelper.swift"
    code = source.read_text()
    assert code.count('"/usr/bin/nettop"') == 2
    (folder / "NettopHelper.swift").write_text(code.replace('"/usr/bin/nettop"', '"' + str(fixture) + '"'))
    (folder / "main.swift").write_text("import Darwin\nexit(runNettopHelper())\n")
    executable = folder / "helper"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-O", "-module-cache-path", str(folder / "ModuleCache"),
                    str(folder / "NettopHelper.swift"), str(folder / "main.swift"), "-o", str(executable)], check=True)
    master, slave = pty.openpty()
    tty.setraw(slave)
    read_end, writer = os.pipe()
    helper = subprocess.Popen([str(executable)], stdin=read_end, stdout=slave, stderr=subprocess.PIPE, close_fds=True)
    os.close(read_end)
    os.close(slave)
    child = None
    try:
        assert select.select([master], [], [], 3)[0], "fixture readiness absent"
        assert b"READY" in os.read(master, 1024), "fixture not ready"
        children = subprocess.check_output(["/usr/bin/pgrep", "-P", str(helper.pid)], text=True).split()
        assert len(children) == 1
        child = int(children[0])
        start = time.monotonic()
        os.close(writer)
        writer = None
        assert helper.wait(timeout=4) == 0
        elapsed = time.monotonic() - start
        assert 1.9 <= elapsed < 4, elapsed
        try:
            os.kill(child, 0)
        except ProcessLookupError:
            pass
        else:
            raise AssertionError("fixture was not reaped")
        print(f"PASS SIGTERM-ignoring child {child}: exact helper timeout SIGKILL and reap in {elapsed:.2f}s")
        print("ALL NETTOP TIMEOUT TESTS PASSED")
    finally:
        if writer is not None:
            os.close(writer)
        if helper.poll() is None:
            helper.wait(timeout=4)
        os.close(master)
