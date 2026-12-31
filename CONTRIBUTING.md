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

## Updating dependencies

GitHub Actions are pinned to full commit hashes, Swift packages by `Package.resolved`, and Android downloads by SHA-256 in `android/gradle/verification-metadata.xml`. Change a version on purpose, read its release notes and advisories, then record the new Android checksums on a trusted network. Start with an empty Gradle cache; a warm one leaves out files that a clean machine still has to download:

```sh
export GRADLE_USER_HOME="$(mktemp -d)"
(cd android && ./gradlew --no-daemon --write-verification-metadata sha256 assembleDebug assembleRelease testDebugUnitTest)
```

Gradle records whatever it downloads, so review every changed line and remove entries for versions no longer used. The command only covers the AAPT2 binary for your own operating system. After an Android Gradle plugin update, also add the `linux`, `osx` and `windows` AAPT2 archives, or CI will reject the build.

## Pull requests

Before opening a pull request, run `git diff --check`, review the diff, and check the whole branch for secrets. Do not include `Local.xcconfig`, a signing identity, logs, paired screens, real addresses, paths, networks or filenames. Include a short reason, commands run, results and any checks not performed. Keep mock, simulator and physical-device results separate. Preserve the MIT notice and third-party attributions.
