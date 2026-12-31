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
        if sys.argv[1] == "android":
            return subprocess.call(["./gradlew", "--no-daemon", "testDebugUnitTest", *sys.argv[2:]],
                                   cwd=ROOT / "android", env=env)
        cache = ROOT / "build/mc"
        cache.mkdir(parents=True, exist_ok=True)
        env.update(CLANG_MODULE_CACHE_PATH=str(cache), SWIFTPM_MODULECACHE_OVERRIDE=str(cache))
        return subprocess.call(["swift", "test", "--package-path", "Packages/ZeroKit", *sys.argv[2:]],
                               cwd=ROOT, env=env)


if __name__ == "__main__":
    sys.exit(main())
