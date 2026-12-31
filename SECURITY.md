# Security

A ZeroDesk session is a bearer credential. **Anyone with it and network access can control the Zero**, including its keyboard, terminal and files. Only pair your own device. Confirm a request on the physical keyboard only if you initiated it and the displayed instructions match. Never share a pairing code, cookies, passwords, signing files or full logs.

## Transport and storage

- Use a trusted Tailscale network and limit access to the Zero’s service port with tailnet grants. Check both Tailscale connections before connecting. HTTP and WebSocket traffic has no application-layer encryption. Outside the tunnel it would expose session credentials and passwords. The accepted IPv4 range is also used for carrier-grade NAT. Address validation alone does **not** prove the VPN is on or authenticate the server.
- The iOS ATS exception is limited to `100.64.0.0/10`. The app uses an ephemeral URL session without a shared cookie jar. The Keychain entry is scoped to the endpoint and does not sync. Android permits cleartext in the manifest and relies on the client to restrict destinations. It keeps one session record outside backups: the address is stored in clear text and the credential is encrypted with an endpoint-specific Android Keystore key. Do not copy data between phones.
- Treat a terminal session like a local shell. Even a command that looks harmless can change the Zero. Never send passwords using the ordinary terminal or attach a terminal screenshot to a report. Use the dedicated Wi-Fi flow. The credentials travel inside the Tailscale tunnel and a saved network persists on the Zero.

## Terminal output

The iPhone terminal renders remote output with SwiftTerm 1.21.0. That release fixes the published advisories about a [crash](https://github.com/migueldeicaza/SwiftTerm/security/advisories/GHSA-9jmh-5x69-6m2p) and [excessive memory use](https://github.com/migueldeicaza/SwiftTerm/security/advisories/GHSA-5f3c-w4m7-9mfw) that affected 1.10.1; update older builds. The app does not let the remote shell read or replace the phone’s clipboard. Terminal output is still untrusted input, including the contents of files printed by a trusted server. Tailscale protects traffic in transit; it does not make the output safe.

## Revoke access

1. If a phone is lost, immediately remove that device from your tailnet or block its access to the service. Deleting the app or forgetting a local credential is **not server-side revocation**.
2. In ZeroDesk 0.5 beta, use **Settings → Signed-in browsers** to revoke the affected session. Reset all sign-ins if you cannot identify it. Pair trusted clients again as needed.
3. ZeroDesk 0.4.x uses a single device-wide access token. A local logout cannot revoke a copied token. As the device owner, stop the service, rotate the token stored in `~/.config/zerodesk/token` using the upstream procedure for your installation, then restart ZeroDesk and re-pair every trusted client. Do not display or share the old or new value. If you cannot rotate it safely, leave access blocked and consult upstream.
4. Check for unwanted changes and rotate any credentials that may have been exposed.

## Report privately

Use [GitHub’s private vulnerability report form](https://github.com/Vypa1nik/cardputer-zero-mobile/security/advisories/new) (**Security → Report a vulnerability**) when enabled. Sign in to GitHub first. If the form is unavailable, ask the maintainer for a private channel in a new issue titled “Private reporting contact requested”. **Do not post the vulnerability, reproduction steps or logs in the issue.** Wait for a private channel before sending any details.

In the private report, include platform, build and ZeroDesk version, impact and minimal steps using a disposable mock. Omit real device names, network details, keys, passwords and screenshots of private data. For server bugs also follow [ZeroDesk’s reporting policy](https://github.com/richardhxwang/ZeroDesk/security).
