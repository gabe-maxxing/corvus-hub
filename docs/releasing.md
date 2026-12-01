# Release maintenance

Open a PR and wait for macOS CI to pass before merging. Tag a tested main commit as `vMAJOR.MINOR.PATCH`. The tag workflow verifies the arm64 bundle and publishes DMG, ZIP and SHA256SUMS. The existing v0.1.0 tag can also be packaged using the manual historical-release input, which builds its original tree.

Without Developer ID CI uses an ad-hoc signature for Apple Silicon. To enable signing, configure `APPLE_DEVELOPER_ID` as the Developer ID Application identity and set `APPLE_CERTIFICATE_P12` (base64 PKCS#12), `APPLE_CERTIFICATE_PASSWORD`, `APPLE_ID`, `APPLE_TEAM_ID`, and `APPLE_APP_PASSWORD` as Actions secrets. The signed path notarizes and staples both the app and DMG.

Set Pages to GitHub Actions. Supply a Sparkle Ed25519 public key as the `SPARKLE_PUBLIC_KEY` repository variable and its corresponding exported private key as the `SPARKLE_PRIVATE_KEY` Actions secret. Back up the private key separately. Release CI signs the ZIP enclosure and appcast, and deploys the feed after the release assets are available.

For a new public version, update the version and SHA-256 in the [tap cask](https://github.com/gabe-maxxing/homebrew-corvus) using the published DMG. Existing cask installs update via Homebrew.
