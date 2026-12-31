<p align="center">
  <img src="ios/CardputerZero/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="104" alt="Cardputer Zero Mobile app icon">
</p>

# Cardputer Zero Mobile

**Control your CardputerZero from an iPhone or Android phone.** Open an app on the Zero, see its display on your phone and use the on-screen keys to navigate. The program keeps running on the Zero. Your phone acts as its display and keyboard.

[iPhone screenshots](#iphone-screenshots) · [Android screenshots](#android-screenshots) · [Interface](#interface) · [Build for iPhone](#iphone) · [Build for Android](#android) · [Pair your Zero](#pair-with-your-zero) · [Customize](#make-it-yours) · [Compatibility](#compatibility)

The clients use SwiftUI on iOS and Jetpack Compose on Android. Both connect to [ZeroDesk CP0](https://github.com/richardhxwang/ZeroDesk) over Tailscale. If your Zero already runs ZeroDesk, you don't need to install anything else on it for this app.

## iPhone screenshots

| First connection | Screen controls | File browser |
| :---: | :---: | :---: |
| [![Setup with an empty Tailscale address field](docs/screenshots/ios-setup.png)](docs/screenshots/ios-setup.png) | [![Screen tab with a color test pattern, directional pad and OK button](docs/screenshots/ios-controls.png)](docs/screenshots/ios-controls.png) | [![Files tab showing example folders and file sizes](docs/screenshots/ios-files.png)](docs/screenshots/ios-files.png) |

Captured on a physical iPhone using an offline build. The display shows a test pattern and the file list contains sample data. Select an image to open it at full size.

## Android screenshots

| First connection | Screen controls | File browser |
| :---: | :---: | :---: |
| [![Connect with an empty address field](docs/screenshots/android-setup.png)](docs/screenshots/android-setup.png) | [![Color bars above the Android keypad](docs/screenshots/android-controls.png)](docs/screenshots/android-controls.png) | [![Sample folders and files with per-item actions](docs/screenshots/android-files.png)](docs/screenshots/android-files.png) |

These are the app’s Jetpack Compose screens rendered offline on a Mac with Robolectric, not captures from a physical Android phone. The color bars and files are examples. [See the sleeping display](docs/screenshots/android-sleep.png) for the wake prompt that appears over a black frame. The keypad stays available.

## Interface

The bottom bar separates the live controls from the tools you use to manage the Zero. For example, open **Apps**, pick an installed program and switch to **Screen** to control it. To bring a file back to your phone, open **Files** instead of typing a command.

| Tab | What you can do |
| --- | --- |
| **Screen** | Watch the Zero's display, move through menus with the directional pad and press or hold a key. If the display goes dark, the keys still work. |
| **Apps** | Browse installed apps and launch one on the Zero. Save your work before switching away from a running app. |
| **Files** | Browse folders, upload or download files, create folders and rename items. Removing an item moves it to the Zero's Trash. |
| **Terminal** | Open an interactive shell on the Zero. Try `uptime` to check how long the device has been running. Commands run on the Zero, not your phone. |
| **Zero** | Check device status, including temperature, available memory and free storage. Manage the connection and find the device settings. |

**Store and Wi-Fi.** Browse the ZeroDesk catalog and follow installation progress. To prepare for another network, save a Wi-Fi profile on the Zero without switching away from the current connection. Use the Wi-Fi form rather than pasting a password into the terminal.

## Before you start

- A CardputerZero with [ZeroDesk CP0](https://github.com/richardhxwang/ZeroDesk/releases) running and authentication enabled.
- [Tailscale](https://tailscale.com/download) on the Zero and the phone, with permission to reach the ZeroDesk port (default `8686`).
- Physical access to the Zero for the first pairing. You confirm the request on its keyboard.
- A Mac with Xcode for the iPhone app, or an Android SDK and JDK for the Android app. Both builds use one local configuration file.

## Build your copy

Copy the HTTPS URL from **Code** on GitHub. From a terminal, run:

```sh
printf 'Repository URL: '
read -r REPOSITORY_URL
git clone "$REPOSITORY_URL" cardputer-zero-mobile
cd cardputer-zero-mobile
cp Local.xcconfig.example Local.xcconfig
```

Edit **only `Local.xcconfig`**, which Git ignores. The two build systems read the same simple `KEY = value` format. No quotes, expressions, comments at the end of a value, or credentials. `Config.xcconfig` supplies defaults. Choose distinct, unique identifiers that do not replace an installed app. You only need the values for your platform.

| Setting | Meaning |
| --- | --- |
| `APP_NAME` | Display name on both phones |
| `PRODUCT_BUNDLE_IDENTIFIER` | Unique iPhone bundle ID, for example `org.example.myzero` |
| `DEVELOPMENT_TEAM` | Your Apple development team ID (not your Apple ID); leave empty for unsigned builds |
| `ANDROID_APPLICATION_ID` | Unique Android application ID, e.g. `org.example.myzero` |
| `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` | Release version and positive integer build number |

### iPhone

Use a Mac with full Xcode 16 or newer selected, the iOS SDK, Git and Python 3.9+. The target requires **iOS 17+**. From the repository root:

```sh
ZERO_SLOW=1 ./Tools/test.sh
./Tools/build-ios.sh
open ios/CardputerZero.xcodeproj
```

The script builds an unsigned Release app; it does not install it. For your phone, add your account in Xcode Settings, use the matching team in `Local.xcconfig`, connect and unlock the phone, enable Developer Mode if prompted, choose the **CardputerZero** scheme and the phone, then press Run. Trust your developer certificate in Settings if required. **Free Apple ID provisioning lasts seven days.** Run from Xcode again to renew. Never commit signing material.

### Android

The app requires **Android 8.0 (API 26) or newer**. For a command-line build, install JDK 21, Android SDK Platform 35, Build Tools 35.0.0 and Python 3.9+. Set `JAVA_HOME` and `ANDROID_HOME` in your shell. You need platform-tools (`adb`) to install on a phone, not to compile. On macOS or Linux, start in the repository root:

```sh
python3 Tools/test.py android
(cd android && ./gradlew --no-daemon assembleDebug assembleRelease)
```

Open `android/` in Android Studio and press Run on a connected phone with USB debugging authorized. Alternatively, with exactly one test device connected, use `adb install android/app/build/outputs/apk/debug/app-debug.apk`. The debug APK is for local testing. The release build is unsigned; you must supply your own signing credentials outside this repository before distributing it.

If Gradle cannot create a lock file under `~/.gradle`, check for missing cache directories or broken links. From the repository root, run `export GRADLE_USER_HOME="$PWD/build/gradle-home"` and repeat both commands in the same shell. The build directory is ignored by Git.

## Pair with your Zero

1. Install and start [ZeroDesk](https://github.com/richardhxwang/ZeroDesk/releases) on the Zero following the upstream CP0 instructions. Keep authentication enabled. Default port: **8686**.
2. Turn on [Tailscale](https://tailscale.com/download) on **both** devices. Check the tailnet permits the phone to reach that port. Find the Zero’s Tailscale IPv4 in the Tailscale app.
3. Launch the client. There is **no default address**. Enter the numeric IPv4 address, optionally followed by `:port`. Do not enter a URL, a hostname or your Wi-Fi address. The client probes `GET /api/sys` without credentials and expects a JSON `401` challenge, not the web page sometimes returned with `200`.
4. Start pairing; keep the app open. If both screens show the same number, compare it and press **OK** on the Zero. If prompted to type the four digits, enter them **on the Zero’s keyboard**, including leading zeros, then press **OK**. Never share the number. If the prompt expires, try again.
5. With the Zero in its menu, open the live screen. Tap a direction, check that the selection moves on **both** displays, then move it back. A first frame alone does not verify a live connection. Leave and reopen the tab and repeat.

**Why only `100.64.0.0/10`?** The client speaks HTTP and WebSocket to the service. Outside an encrypted tunnel, the controlling session and any passwords would travel in clear text. Only canonical IPv4 addresses from `100.64.0.0` to `100.127.255.255` are accepted. That range alone does not authenticate a peer or guarantee a Tailscale route. Check the VPN first. iOS limits its ATS exception to this [CIDR range](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsexceptiondomains). See [Security](SECURITY.md) for storage, revocation and reporting.

## Compatibility

The tag and release lists were checked on 2026-12-31. The latest tagged stable release was **0.4.3**; **0.5.0-beta** was a prerelease. The table distinguishes the earlier private client from this public port. A mock checks specific protocol behavior, not an entire server version.

| ZeroDesk | Upstream source | Physical device evidence | Loopback coverage |
| --- | --- | --- | --- |
| [0.4.2](https://github.com/richardhxwang/ZeroDesk/blob/v0.4.2/agent/pair.go) | Compare code, then OK | Original iPhone client verified by the author; see the public client check below | Legacy challenge, approval, authenticated requests, stale first frame |
| [0.4.3](https://github.com/richardhxwang/ZeroDesk/blob/v0.4.3/agent/pair.go) | Same pairing handler as 0.4.2 | Not verified | Same shared legacy fixture, not a separate server installation |
| [0.5.0-beta](https://github.com/richardhxwang/ZeroDesk/blob/v0.5.0-beta/agent/pair.go) | `confirm: code` by default, configurable `ok`; [30-day sliding session](https://github.com/richardhxwang/ZeroDesk/blob/v0.5.0-beta/agent/sessions.go) | Not verified | Both confirmation modes, waiting, approval, cleared cookies and authenticated request; no 30-day endurance test |

**Physical iPhone check (1.0.0, build 1).** The author paired the Release app with a real CardputerZero over Tailscale. Arrow taps moved the menu selection on both displays, including after leaving and reopening Screen. This exercised HTTP pairing and the live WebSocket with the scoped ATS exception. The server tag was not recorded for this run, so the result is not attributed to a specific release.

**Other checks.** Android was tested on the JVM and its Compose screens were rendered on a Mac. No physical Android run is claimed. Store installation and Wi-Fi saving were tested only with local fixtures.

## Make it yours

- **Name, identity and version:** use the one local override above. Never put an endpoint, access key or password there.
- **Icon:** replace `ios/CardputerZero/Assets.xcassets/AppIcon.appiconset/icon-1024.png` with one opaque 1024 × 1024 PNG; both builds use this source. Strip metadata and preserve any required notices.
- **Appearance:** edit `Theme.swift` under `ios/CardputerZero/` or `Theme.kt` in the Android app. Keep UI text in the English String Catalog and Android string resources.
- **Tabs:** edit `AppTab.enabled` in [AppTab.swift](ios/CardputerZero/AppTab.swift) or `Tab.enabled` in [MainActivity.kt](android/app/src/main/java/org/cardputer/zero/MainActivity.kt). To hide Terminal, use `static let enabled: [AppTab] = [.screen, .apps, .files, .zero]` or `val enabled = listOf(SCREEN, APPS, FILES, ZERO)`. Keep Screen and Zero for navigation and connection settings. To add a tab, define its case, localized label, icon and view in the same navigation file. No protocol changes are needed.
- **Core:** `Packages/ZeroKit` is a local Swift package; UI code belongs in `ios/`. Android is a Kotlin/Compose client. The two implementations share the protocol fixtures in `Tools/`, not a cross-platform UI wrapper.

## Troubleshooting and limits

- **Cannot connect:** verify that both peers are online, the IP belongs to your Zero, port 8686 is reachable and ZeroDesk is running with authentication. A browser page, a redirect or HTML error is not an API response. Never work around errors by allowing all HTTP loads.
- **Approval timed out or session rejected:** check the prompt on the physical Zero, cancel any stale request and pair again. Only one active Zero at a time is supported. Credentials are scoped to the endpoint. A multi-device switcher is a possible future extension.
- **Black frame:** the Zero may have turned its display off. Press a key to wake it. The timeout is **Dark Time** in the Zero menu. Consider the current menu selection before pressing OK.
- **First frame looks old:** on 0.4.2 the client deliberately opens a second stream to wake capture. An adaptive key-release pulse (code 766) requests fresher frames during activity and backs off under load. A quiet screen should continue answering pings.
- **Files:** deletion means moving to Trash. If the device cannot move an item there, the client must not permanently delete it instead. Terminal commands are not covered by this safeguard.
- **Xcode:** If you see `could not build Objective-C module 'SwiftShims'`, check the cache location. SwiftTerm is pinned to 1.10.1 to avoid the newer Metal toolchain requirement. Use the scripts if the global Swift/Clang module cache is unavailable. They put the cache in `build/mc`.
- **Testing:** use [the mock runner](CONTRIBUTING.md) for Wi-Fi and store tests, never a real install or a real password. The loopback server and its test-only connection path are not part of the app.

## For developers

| Path | Start here to… |
| --- | --- |
| `ios/CardputerZero/` | Change the native iPhone screens, navigation and English copy. |
| `Packages/ZeroKit/` | Work on the Swift protocol client, frame decoder and key handling independently of SwiftUI. |
| `android/app/src/main/` | Change the Kotlin client, Compose screens and Android resources. |
| [`Tools/mock_zero.py`](Tools/mock_zero.py) | See how the loopback fixtures model pairing, screen updates and device operations. |

Read [CONTRIBUTING.md](CONTRIBUTING.md) to run the test suites. See [SECURITY.md](SECURITY.md) for private reporting and how to revoke access to a lost phone.

## Credits and license

Created by **Kristián Veselý**. This independent project is not an official product of M5Stack or the ZeroDesk authors. The app icon comes from ZeroDesk. The iPhone terminal uses [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm).

[MIT](LICENSE) © Kristián Veselý. Keep the copyright and permission notice in redistributed copies or substantial portions. See [Third-party notices](THIRD_PARTY.md) for ZeroDesk, the icon, SwiftTerm and Android dependencies.
