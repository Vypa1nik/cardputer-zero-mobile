#!/usr/bin/env python3
"""Run one suite with fresh 0.4 and 0.5 fixtures, no real device access."""
import contextlib
import os
from pathlib import Path
import secrets
import selectors
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]


@contextlib.contextmanager
def fixture(folder, mode, env):
    log = folder / (mode + ".log")
    helper = subprocess.Popen(
        [sys.executable, str(ROOT / "Tools/mock_zero.py"), "0", str(log), mode],
        stdout=subprocess.PIPE, text=True, env=env, cwd=folder,
    )
    try:
        assert helper.stdout is not None
        with selectors.DefaultSelector() as selector:
            selector.register(helper.stdout, selectors.EVENT_READ)
            if not selector.select(timeout=10):
                raise RuntimeError("Mock startup timed out")
        port = int(helper.stdout.readline())
        if not 0 < port < 65536:
            raise RuntimeError("Invalid fixture port")
        yield str(port), str(log)
    finally:
        helper.terminate()
        helper.wait(timeout=10)
        if helper.stdout:
            helper.stdout.close()


def run_swift(options, env):
    cache = ROOT / "build/mc"
    cache.mkdir(parents=True, exist_ok=True)
    env.update(CLANG_MODULE_CACHE_PATH=str(cache), SWIFTPM_MODULECACHE_OVERRIDE=str(cache))
    # SwiftPM succeeds even for empty selections and skipped XCTest cases.
    # On macOS its xUnit file can contain only the separate Swift Testing run.
    passed = 0
    skipped = []
    cmd = ["swift", "test", "--package-path", "Packages/ZeroKit", *options]
    with subprocess.Popen(cmd, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True, errors="replace") as suite:
        assert suite.stdout is not None
        for line in suite.stdout:
            print(line, end="", flush=True)
            if line.startswith("Test Case '"):
                if "' passed (" in line:
                    passed += 1
                elif "' skipped (" in line:
                    skipped.append(line)
        status = suite.wait()
    if status:
        return status
    expected_skip = ("ZERO_SLOW" not in env and len(skipped) == 1 and
                     "MockServerTests testQuietConnectionStaysOpen]" in skipped[0])
    if not passed or (skipped and not expected_skip):
        sys.exit("No passing XCTest cases or unexpected skips; check the fixture output above.")
    return 0


def run_android(options, env):
    # Ignore stale XML (including a successful Gradle dry run).
    results = ROOT / "android/app/build/test-results/testDebugUnitTest"
    previous = {p: p.stat().st_mtime_ns for p in results.glob("TEST-*.xml")}
    cmd = ["./gradlew", "--no-daemon", "testDebugUnitTest", *options]
    status = subprocess.call(cmd, cwd=ROOT / "android", env=env)
    if status:
        return status
    cases = [case for report in results.glob("TEST-*.xml")
             if report.stat().st_mtime_ns != previous.get(report)
             for case in ET.parse(report).iter("testcase")]
    if not cases or any(case.find("skipped") is not None for case in cases):
        sys.exit("No Android test results or unexpected skips; check testDebugUnitTest reports.")
    return 0


def main():
    os.umask(0o077)
    if len(sys.argv) < 2 or sys.argv[1] not in ("swift", "android"):
        sys.exit("usage: test.py swift|android [test options]")
    with tempfile.TemporaryDirectory(prefix="zero-tests-") as temp, contextlib.ExitStack() as stack:
        folder = Path(temp)
        env = dict(os.environ, ZERO_MOCK_KEY=secrets.token_hex(24), NO_PROXY="127.0.0.1,localhost",
                   no_proxy="127.0.0.1,localhost")
        for mode, name in [("legacy", "ZERO_MOCK"), ("code", "ZERO_MOCK_BETA"), ("ok", "ZERO_MOCK_OK")]:
            port, log = stack.enter_context(fixture(folder, mode, dict(env, TMPDIR=temp)))
            env[name + "_PORT"], env[name + "_LOG"] = port, log
        suite = run_android if sys.argv[1] == "android" else run_swift
        return suite(sys.argv[2:], env)


if __name__ == "__main__":
    sys.exit(main())
