# macOS release signing

Release certificate SHA-256: `F1CE6FDF6217A02BFEE0D703A9E0C976208EFEA9B95D5E00394A1CD8C9FE2E2D`

The `build` job of the Release workflow runs in the `release` environment, which only
`main` can use. It imports this project’s dedicated self-signed certificate from
`MACOS_RELEASE_P12` (base64 PKCS#12) and `MACOS_RELEASE_PASSWORD` into a temporary
runner keychain. The fingerprint must match. Keep the original identity in the
maintainer’s login keychain. Restore that identity if either secret is lost.
Never commit private keys. Review changes to workflows and release scripts
before merging them.

A consistent signing identity can help macOS recognize an update. The first
transition may require renewed permissions. This certificate does not provide
Apple notarization or Developer ID trust.
