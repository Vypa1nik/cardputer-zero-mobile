# Cardputer Zero Mobile

Native iPhone and Android remotes for a CardputerZero running [ZeroDesk CP0](https://github.com/richardhxwang/ZeroDesk). See the live display, move through menus, launch apps, manage files, open a terminal, check system status, browse the store and save Wi-Fi profiles. No custom agent or firmware is required.

Created by **Kristián Veselý**. This is an independent project, not an official product of M5Stack or the ZeroDesk authors. English interface and documentation.

## Build your copy

Use the HTTPS clone URL shown by **Code** on your copy of the repository. The command below uses a shell variable so forks need no source edits.

```sh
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

Use a recent Android Studio or a JDK 21, Android SDK Platform 35, Build Tools 35.0.0 and platform-tools. Set `JAVA_HOME` and `ANDROID_HOME` in your shell. On macOS or Linux with Python 3.9+:

```sh
python3 Tools/test.py android
(cd android && ./gradlew --no-daemon assembleDebug assembleRelease)
```

Open `android/` in Android Studio and press Run on a connected phone with USB debugging authorized. Alternatively, with exactly one test device connected, use `adb install android/app/build/outputs/apk/debug/app-debug.apk`. The debug APK is for local testing. The release build is unsigned; you must supply your own signing credentials outside this repository before distributing it.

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
| [0.4.2](https://github.com/richardhxwang/ZeroDesk/blob/v0.4.2/agent/pair.go) | Compare code, then OK | Original iPhone client verified by the author; this port not verified | Legacy challenge, approval, authenticated requests, stale first frame |
| [0.4.3](https://github.com/richardhxwang/ZeroDesk/blob/v0.4.3/agent/pair.go) | Same pairing handler as 0.4.2 | Not verified | Same shared legacy fixture, not a separate server installation |
| [0.5.0-beta](https://github.com/richardhxwang/ZeroDesk/blob/v0.5.0-beta/agent/pair.go) | `confirm: code` by default, configurable `ok`; [30-day sliding session](https://github.com/richardhxwang/ZeroDesk/blob/v0.5.0-beta/agent/sessions.go) | Not verified | Both confirmation modes, waiting, approval, cleared cookies and authenticated request; no 30-day endurance test |

## Make it yours

- **Name, identity and version:** use the one local override above. Never put an endpoint, access key or password there.
- **Icon:** replace `ios/CardputerZero/Assets.xcassets/AppIcon.appiconset/icon-1024.png` with one opaque 1024 × 1024 PNG; both builds use this source. Strip metadata and preserve any required notices.
- **Appearance:** edit `Theme.swift` under `ios/CardputerZero/` or `Theme.kt` in the Android app. Keep UI text in the English String Catalog and Android string resources.
- **Core:** `Packages/ZeroKit` is a local Swift package; UI code belongs in `ios/`. Android is a Kotlin/Compose client. The two implementations share the protocol fixtures in `Tools/`, not a cross-platform UI wrapper.

## Troubleshooting and limits

- **Cannot connect:** verify that both peers are online, the IP belongs to your Zero, port 8686 is reachable and ZeroDesk is running with authentication. A browser page, a redirect or HTML error is not an API response. Never work around errors by allowing all HTTP loads.
- **Approval timed out or session rejected:** check the prompt on the physical Zero, cancel any stale request and pair again. Only one active Zero at a time is supported. Credentials are scoped to the endpoint. A multi-device switcher is a possible future extension.
- **Black frame:** the Zero may have turned its display off. Press a key to wake it. The timeout is **Dark Time** in the Zero menu. Consider the current menu selection before pressing OK.
- **First frame looks old:** on 0.4.2 the client deliberately opens a second stream to wake capture. An adaptive key-release pulse (code 766) requests fresher frames during activity and backs off under load. A quiet screen should continue answering pings.
- **Files:** deletion means moving to Trash. If the device cannot move an item there, the client must not permanently delete it instead. Terminal commands are not covered by this safeguard.
- **Xcode:** SwiftTerm is pinned to 1.10.1 to avoid the newer Metal toolchain requirement. Use the scripts if the global Swift/Clang module cache is unavailable. They put the cache in `build/mc`.
- **Testing:** use [the mock runner](CONTRIBUTING.md) for Wi-Fi and store tests, never a real install or a real password. The loopback server and its test-only connection path are not part of the app.

## License

[MIT](LICENSE) © Kristián Veselý. Keep the copyright and permission notice in redistributed copies or substantial portions. See [Third-party notices](THIRD_PARTY.md) for ZeroDesk, the icon, SwiftTerm and Android dependencies.
