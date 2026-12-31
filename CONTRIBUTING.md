# Contributing

Start with the [build instructions](README.md). Work on a branch and keep changes focused. Add a regression test for behavior changes. Run these commands from the repository root:

```sh
ZERO_SLOW=1 ./Tools/test.sh
./Tools/build-ios.sh
python3 Tools/test.py android
(cd android && ./gradlew --no-daemon assembleRelease)
```

The Swift commands require macOS and Xcode; the Android commands require the Android SDK, JDK and a POSIX host. The fixture launcher picks free loopback ports and starts a fresh process for each confirmation mode. It uses disposable test credentials and temporary directories. The terminal fixture runs a local shell with fake `sudo` and `nmcli`: only run trusted test code. Never use a real Zero for an automated test. In particular, test store installs and Wi-Fi saving **only** on the fixture.

Before opening a pull request, run `git diff --check`, review the diff, and check the whole branch for secrets. Do not include `Local.xcconfig`, a signing identity, logs, paired screens, real addresses, paths, networks or filenames. Include a short reason, commands run, results and any checks not performed. Keep mock, simulator and physical-device results separate. Preserve the MIT notice and third-party attributions.
