# Cardputer Zero Mobile

These are project goals, not a record of completed checks. Both native clients target stock ZeroDesk on one CardputerZero over Tailscale. Keep the interface in English. See [Compatibility](../README.md#compatibility) for the scope of testing.

1. Keep signing credentials out of the repository. Share one icon and a configuration file with an optional ignored override. Verify from a clean checkout.
2. Start without an address. Validate the Tailscale IPv4 literal, check the unauthenticated JSON challenge, then pair with physical confirmation. Disable redirects and automatic credential persistence. Keep one active connection and separate credentials by endpoint.
3. Exercise confirmation modes and black frames against a loopback mock. Preserve double-open, adaptive pulse, key release, terminal, trash-only deletion, store and Wi-Fi safeguards. Separate device checks from fixture results.
4. Centralize navigation, visual tokens and English resources. Document both build paths, extension points, security model and limits. Run both test suites, clean builds and a history and image audit before release.
