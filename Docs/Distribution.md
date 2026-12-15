# Distributing LatexOCR for macOS

For local development, use `make run`. To distribute a download outside the Mac App Store, use an Apple Developer team with a **Developer ID Application** signing identity and an Xcode account authorized to submit for notarization.

1. Update `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`, regenerate the project with `xcodegen generate`, and run `make test`.
2. Use **Product → Archive** with the LatexOCR scheme. In Organizer, select the new archive and use **Distribute App → Direct Distribution** with the intended team. Check the bundle identifier, Apple silicon architecture, hardened runtime and signing identity.
3. Wait for Apple to accept the submission. Export the notarized `LatexOCR.app` outside a synced folder. Keep model weights, private keys, logs, and the Xcode archive out of the release.
4. Run the packaging check from the repository root.

```sh
Tools/package-release.sh /path/to/LatexOCR.app
```

The script creates a ZIP, unpacks it, checks the signature, validates the stapled ticket and runs a Gatekeeper assessment. It places the verified ZIP and SHA-256 checksum under `dist/`. Test a fresh copy of that ZIP with a sample equation before attaching both files to the GitHub release for the matching tag.

After downloading both files from GitHub into the same directory, check the archive with `shasum -a 256 -c LatexOCR-0.2.0-macOS-arm64.zip.sha256`, substituting the version you downloaded.

For details, see [Apple’s notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).
