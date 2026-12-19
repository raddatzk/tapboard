# Releasing tapboard

A release builds `tapboard.app` as a signed, notarized, stapled arm64 bundle, publishes it as a
GitHub release with a disk image (`tapboard-VERSION.dmg`, for downloading by hand), a zip
(`tapboard-VERSION.zip`, for Sparkle and Homebrew) and Sparkle's update feed (`appcast.xml`),
and updates the Homebrew cask in [raddatzk/homebrew-tap](https://github.com/raddatzk/homebrew-tap):

```bash
brew install --cask raddatzk/tap/tapboard
```

People without Homebrew download the disk image from the release and drag the app to Applications. Either way the app updates itself with
**Sparkle 2** (CONCEPT.md "Distribution"): it reads
`https://github.com/raddatzk/tapboard/releases/latest/download/appcast.xml` once a day (switchable
in Settings → General → Updates) and on "Check for Updates…" in the menu, and installs only updates
signed with the EdDSA key whose public half is in the app (`SUPublicEDKey`). The cask says
`auto_updates true`, so `brew upgrade` leaves a self-updating install alone.

The pipeline is the one from `../shareparty` and `../sshvault`: [`scripts/`](../scripts),
[`packaging/`](../packaging) and [`.github/workflows/release.yml`](../.github/workflows/release.yml).
Unlike shareparty, tapboard has no extension, no App Group and no keychain access group, so it needs
**no provisioning profile**; it has no entitlements file either (no sandbox, hardened runtime only).
What it adds is Sparkle: the framework's helpers are re-signed with our identity (library
validation only loads frameworks of the same team) and the release writes the appcast.

## Scripts

| Script | What it does |
| --- | --- |
| [`scripts/build-app.sh`](../scripts/build-app.sh) | xcodegen generate → `xcodebuild` Release (arm64, packages in `build/SourcePackages`) → assemble `build/tapboard.app` → stamp version (`CFBundleShortVersionString` from the tag, `CFBundleVersion` the commit count, which Sparkle compares) → sign. `IDENTITY` picks the identity: `Developer ID Application` (default, secure timestamp), `Apple Development`, or `-` (ad-hoc smoke test). |
| [`scripts/sign-app.sh`](../scripts/sign-app.sh) | Inside-out signing with the hardened runtime: Sparkle's XPC services, `Autoupdate`, `Updater.app`, the framework, then the app. Also used by `make build`. |
| [`scripts/make-dmg.sh`](../scripts/make-dmg.sh) | The disk image window: the app on the left, the Applications link on the right, a background in tapboard's colour with an arrow and "Drag tapboard to Applications" (`packaging/dmg/background.swift`, 1x and 2x). The layout comes from [dmgbuild](https://github.com/dmgbuild/dmgbuild) (`packaging/dmg/settings.py`), which writes the window settings without Finder scripting, so it runs on CI; it is installed once into the venv `build/dmgbuild` at a pinned version. Signs the image with the given identity. Used by `release-dmg.sh`. |
| [`scripts/release-dmg.sh`](../scripts/release-dmg.sh) | The release's disk image: `make-dmg.sh` with Developer ID on the stapled app, then notarize, staple and check with Gatekeeper. Used by `release-app.sh` and `attach-dmg.sh`. |
| [`scripts/attach-dmg.sh`](../scripts/attach-dmg.sh) | For a release that is already out: takes the app from its zip (nothing is rebuilt), makes the disk image with `release-dmg.sh` and uploads it to that release. Run by the **Disk image** workflow (Actions → Disk image → Run workflow, with the tag). |
| [`scripts/release-app.sh`](../scripts/release-app.sh) | For a tag: build with Developer ID, notarize (`notarytool --wait`), staple, check with Gatekeeper (`spctl`), zip to `build/tapboard-VERSION.zip`, package the stapled app as `build/tapboard-VERSION.dmg` (`scripts/release-dmg.sh`), write `build/appcast.xml` with Sparkle's `generate_appcast` (signed with the EdDSA key), render the cask and commit it to the tap checkout. `--dry-run` skips the tag checks. Refuses to build without a Sparkle public key. |
| [`scripts/ci-signing.sh`](../scripts/ci-signing.sh) | CI only: the Developer ID identity in a temporary keychain, the notary API key and the Sparkle private key as files (`setup`), removed again (`cleanup`). |

Local ad-hoc smoke test (no Apple account, no network):

```bash
IDENTITY=- scripts/build-app.sh
```

## One-time setup

### 1. Apple Developer

Same account and team as the sibling apps (`MDQY93XVHF`):

- The **Developer ID Application** certificate in the login keychain (already there: `make build`
  signs with it).
- An **App Store Connect API key of its own** for notarization, like each sibling app has: App Store
  Connect → Users and Access → Integrations → App Store Connect API → Team Keys → "+", name
  `tapboard notarization`, role *Developer*. Download the `AuthKey_XXXXXXXXXX.p8` **once** (it
  can't be downloaded again) and note the **Key ID** and the **Issuer ID** shown above the list.
  Nothing else is needed in the developer portal: no App ID, no App Group, no provisioning profile.

### 2. Sparkle key

Sparkle signs every update with an EdDSA key. tapboard has its own, in the keychain account
`tapboard` (like the separate notary keys). Create it once on your Mac; the private key goes into
the login keychain, the public key is printed:

```bash
scripts/build-app.sh   # once, if build/SourcePackages doesn't exist yet: fetches Sparkle's tools
build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account tapboard
```

- Put the printed public key into `project.yml` as `SPARKLE_PUBLIC_KEY` and commit it (it is public).
  From then on every build can update itself; builds without it say "This build doesn't update itself".
- Export the private key for CI, store it as the secret `SPARKLE_PRIVATE_KEY`, delete the file:
  `generate_keys --account tapboard -x sparkle-private-key.txt`.
- **Don't lose it.** Without the private key no installed copy accepts an update again; keep a
  backup (the exported text in a password manager). `generate_keys --account tapboard -p` prints the
  public key again, `-f file` imports the private key on another Mac.

### 3. The Homebrew tap

The public repo `raddatzk/homebrew-tap` (shared with the sibling apps). The cask goes to
`Casks/tapboard.rb`.

### 4. Local releases (optional)

Store the notary credentials once as a keychain profile:

```bash
xcrun notarytool store-credentials tapboard-notary \
  --key /path/to/AuthKey_XXXXXXXXXX.p8 --key-id KEY_ID --issuer ISSUER_ID
```

Then, on a clean checkout at the tag, with the tap cloned alongside:

```bash
git checkout v0.1.0
scripts/release-app.sh v0.1.0 ../homebrew-tap   # build, notarize, staple, zip, disk image, appcast, cask
# the script prints the publish commands (gh release create … dmg zip appcast.xml, git -C ../homebrew-tap push)
```

`NOTARY_PROFILE=name` selects another keychain profile; `NOTARY_KEY` / `NOTARY_KEY_ID` / `NOTARY_ISSUER` use an API key file directly. The Sparkle key comes
from the login keychain; `SPARKLE_KEY_FILE` points at an exported one instead.

### 5. CI secrets

CI is the normal path. The workflow runs in the `release` GitHub Environment; add these secrets to it
(repo → Settings → Environments → `release`) and restrict its deployment refs to `v*` tags (and
`main` for dry runs).

| Secret | How to produce it |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | Export the Developer ID Application identity (cert **+** private key) from Keychain Access as a `.p12`, then `base64 -i identity.p12 \| pbcopy`. |
| `DEVELOPER_ID_P12_PASSWORD` | The password set when exporting the `.p12`. |
| `NOTARY_API_KEY_BASE64` | `base64 -i AuthKey_XXXXXXXXXX.p8 \| pbcopy` (tapboard's own key). |
| `NOTARY_API_KEY_ID` | The API key's Key ID. |
| `NOTARY_API_ISSUER_ID` | The API key's Issuer ID. |
| `SPARKLE_PRIVATE_KEY` | The contents of the file `generate_keys -x` wrote. |
| `TAP_TOKEN` | A fine-grained PAT with **Contents: read and write** on `raddatzk/homebrew-tap`. |

With `gh` (secrets read from stdin or prompted, so they stay out of the shell history):

```bash
gh api -X PUT repos/raddatzk/tapboard/environments/release -F 'deployment_branch_policy[protected_branches]=false' -F 'deployment_branch_policy[custom_branch_policies]=true'
gh api -X POST repos/raddatzk/tapboard/environments/release/deployment-branch-policies -f name='v*' -f type=tag
gh api -X POST repos/raddatzk/tapboard/environments/release/deployment-branch-policies -f name=main -f type=branch
base64 -i identity.p12 | gh secret set DEVELOPER_ID_P12_BASE64 --env release --repo raddatzk/tapboard
gh secret set DEVELOPER_ID_P12_PASSWORD --env release --repo raddatzk/tapboard
base64 -i AuthKey_XXXXXXXXXX.p8 | gh secret set NOTARY_API_KEY_BASE64 --env release --repo raddatzk/tapboard
gh secret set NOTARY_API_KEY_ID --env release --repo raddatzk/tapboard
gh secret set NOTARY_API_ISSUER_ID --env release --repo raddatzk/tapboard
gh secret set SPARKLE_PRIVATE_KEY --env release --repo raddatzk/tapboard < sparkle-private-key.txt
gh secret set TAP_TOKEN --env release --repo raddatzk/tapboard
gh secret list --env release --repo raddatzk/tapboard
```

The runner must have an Xcode with the macOS 27 SDK: GitHub's image `xcode-27` (macOS 27, arm64);
there is no `macos-27` label, and `macos-26` lacks the SDK. The app itself runs on macOS 26 and later.

## Cutting a release

1. `main` is green; the tag gives the version, the commit count the build number.
2. Tag and push: `git tag v0.1.0 && git push origin v0.1.0`.
3. The `Release` workflow: tests, Developer ID build, notarization, staple, Gatekeeper check, appcast,
   a GitHub release with `tapboard-0.1.0.dmg`, `tapboard-0.1.0.zip` and `appcast.xml`, and the cask pushed to the tap.
4. Verify: `brew update && brew install --cask raddatzk/tap/tapboard`, and in an older copy
   "Check for Updates…".

### Dry run

Run the workflow by hand (Actions → Release → *Run workflow*): tests, build, real signing,
notarization and appcast, **without** publishing. The disk image, the zip and the feed stay as a workflow artifact
(`tapboard-app`, 7 days).
