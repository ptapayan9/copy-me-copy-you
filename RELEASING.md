# Mac downloads and releases

## Check a public download

Download `Copy-Me-Copy-You.dmg` and `SHA256SUMS` from the **same** [stable GitHub release](https://github.com/ptapayan9/copy-me-copy-you/releases). Save both in a new folder and run the following commands there.

```sh
shasum -a 256 Copy-Me-Copy-You.dmg
cat SHA256SUMS
codesign --verify --strict --verbose=2 Copy-Me-Copy-You.dmg
spctl --assess --type open --context context:primary-signature --verbose=4 Copy-Me-Copy-You.dmg
```

Compare the 64-character SHA-256 value with the release notes and checksum file. The hash detects a mismatch. The macOS checks verify the signature and assess the image under system policy. Stop if the numbers differ, the signer is unexpected, or Gatekeeper rejects the image. Keep system security checks enabled.

Drag the app into Applications, eject the disk image, then open the installed app. Start history explicitly. Accessibility is optional. See the [setup guide](Setup.txt) for the manual paste option.

## Prepare a maintainer draft

Use the Apple silicon toolchain described in the [README](README.md#build-and-verify), Python 3.9 or newer, GitHub CLI authenticated to the repository, and a graphical macOS login. Set the version and build number in `Mac/Info.plist`. Commit and push the reviewed changes to `main`. Run from a clean checkout.

```sh
Scripts/release draft
```

This manual command creates a GitHub **draft prerelease** named `v<version>-preview.<build>` for maintainers with push access. It archives the exact commit, compiles it in a temporary directory, runs Blood and native tests, verifies the mounted installer and checks the release failure cases. It uploads only `Copy-Me-Copy-You-Local-Test.dmg` and `SHA256SUMS`, then downloads both files and compares their bytes with the local artifacts. Local copies are under `build/releases/`.

This draft carries an ad hoc signature. **Keep it unpublished.** The public release command creates a separate signed disk image. [GitHub restricts draft visibility to users with push access.](https://docs.github.com/en/rest/releases/releases#list-releases)

## Set up Apple signing

1. Install a [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates) with its private key on the signing Mac. Use the Apple Developer team that owns the application. Keep all signing keys on that Mac.
2. Set `APPLE_TEAM_ID` in your shell to your ten-character team ID. `Scripts/signing-identity` checks for exactly one matching valid signing identity.
3. Run `xcrun notarytool store-credentials copy-me-copy-you-notary` and follow the prompts to store and validate a Keychain profile. If one already exists under another name, set `NOTARY_PROFILE` to that name. Keep passwords, application-specific passwords and API keys out of the repository, command history and chat.
4. Run `Scripts/package --distribution` for a signed rehearsal without publishing to GitHub. This sends the signed DMG to Apple. On a separate Mac, test a normal downloaded installation including first launch, Keychain access after restart, manual and optional automatic paste, and login registration.

The package follows Apple's [distribution](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) and [notarization](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) guidance. It signs the app with the hardened runtime and a secure timestamp, signs the disk image, submits the outer DMG to Apple and requires an accepted result. It staples and validates the ticket and uses Gatekeeper to assess the disk and the contained app. A signing or verification error stops the process.

## Publish a stable version

```sh
Scripts/release publish
```

This command is for an authorized public release. It requires a clean checkout matching GitHub `main`, a new version tag, a valid signing identity and a working notary profile. It builds a fresh release, verifies the distribution checks, uploads the signed installer and its checksum to a new draft, checks the target commit and downloads the assets for comparison. Only then does it publish the stable release as latest.

The script checks [GitHub's latest asset URLs](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases) without authentication before updating the download section of your local README. Review and push that README change after the first successful release. Later releases reuse the same download URLs.

If a draft upload or verification fails, inspect the draft and the printed error. Existing tags and releases are never overwritten by this command. A failure after publication leaves the release in place for explicit review. Resolve the issue before advertising the link. Never convert the ad hoc preview into a public release.
