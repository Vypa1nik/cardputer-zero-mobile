# Contributing

Start with the [build instructions](README.md). Work on a branch and keep changes focused. Add a regression test for behavior changes. Run these commands from the repository root:

```sh
ZERO_SLOW=1 ./Tools/test.sh
./Tools/build-ios.sh
python3 Tools/test.py android
(cd android && ./gradlew --no-daemon assembleRelease)
```

Use the prerequisites in the README. Run the scripts on a trusted host with Python 3.9+, Bash and PTY support. `ZERO_SLOW=1` includes the Swift idle test; without it the runner permits just that skip alongside passing tests. Direct `swift test` or Gradle runs without the fixtures can skip integration tests. Check the XCTest result, not a separate Swift Testing summary with zero cases. Android runs JVM unit tests, not device tests.

Run only code you trust, including changes to test scripts and build files. Do not run untrusted pull requests with access to signing keys or shared writable build caches. The fixture launcher picks free loopback ports and starts a fresh process for each confirmation mode. It uses disposable test credentials and temporary directories. The terminal fixture runs a real local shell with fake `sudo` and `nmcli`. It is not a sandbox. Never set or share `ZERO_MOCK_KEY` yourself or publish the fixture logs. Never use a real Zero for an automated test. In particular, test store installs and Wi-Fi saving **only** on the fixture.

Before opening a pull request, run `git diff --check`, review the diff, and check the whole branch for secrets. Do not include `Local.xcconfig`, a signing identity, logs, paired screens, real addresses, paths, networks or filenames. Include a short reason, commands run, results and any checks not performed. Keep mock, simulator and physical-device results separate. Preserve the MIT notice and third-party attributions.
