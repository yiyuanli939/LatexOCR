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

After downloading both files from GitHub into the same directory, check the archive with `shasum -a 256 -c LatexOCR-0.6.2-macOS-arm64.zip.sha256`, substituting the version you downloaded.

For details, see [Apple’s notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

## Signed updates

The app checks the signed `appcast.xml` on the main branch. The feed contains a single full ZIP for the current stable release. The Ed25519 signing key stays in the maintainer's login keychain under the Sparkle account `org.latexocr.LatexOCR`. Its public half must match `SUPublicEDKey` in the installed app. Keep the original key when publishing an update.

After packaging and testing the notarized app, run the following command with the new ZIP filename.

```sh
python3 Tools/sign-update.py dist/LatexOCR-0.6.2-macOS-arm64.zip
```

The tool uses Sparkle from the Xcode package artifacts. Pass `--bin` if your Derived Data path differs. It verifies the bundle, the key, both signatures, the bundle identifier, the build number and the GitHub download URL. Upload the exact ZIP and checksum to the corresponding GitHub release. For subsequent releases, publish the generated feed on main once the archive is publicly downloadable. Preserve the signed bytes including the XML comment.

Download the feed from the URL in the installed Info.plist and compare its bytes with the generated file. Verify the downloaded ZIP and feed against the public key embedded in the signed app. This step uses CryptoKit and needs no Keychain access.

```sh
python3 Tools/sign-update.py --verify-feed /path/to/appcast.xml /path/to/LatexOCR-0.6.2-macOS-arm64.zip
```

Use **Check for Updates…** in a copy of the previous Sparkle-enabled version to test the upgrade. Versions before 0.6.2 require a manual download.

## Mac App Store

Archive the `LatexOCRStore` scheme with a separate Derived Data directory. Supply the Apple developer team in Xcode or through `DEVELOPMENT_TEAM`. Use automatic signing for the registered `org.latexocr.LatexOCR.store` identifier and distribute the archive through App Store Connect.

Check that App Sandbox, outgoing connections and user-selected file access are enabled. Verify that the archive contains the privacy manifest and excludes Sparkle and its feed keys. This build uses the Mac App Store for updates. It omits direct Word document export, which relies on a local Word installation. Its model files, preferences and history live in the sandbox. Quit the other edition before testing the global shortcut.

Use [Privacy.md](Privacy.md) and [Support.md](Support.md) as the public references. Keep review contact information in App Store Connect only.
