# Development

Open `SwiftBot.xcodeproj` in Xcode and select the **SwiftBot** scheme. The Xcode project is generated from [project.yml](../project.yml) using XcodeGen.

## Prerequisites

- Apple silicon Mac running **macOS 26+**
- **Xcode** (with macOS 26 SDK)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) if modifying `project.yml` (the generated `.xcodeproj` is checked in)
- **Node.js** (for the local WebUI preview server and regression tests)

## Build & test

```sh
# Build and test the macOS app
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug build
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug test

# Regenerate the Xcode project after editing project.yml
xcodegen

# Preview the Admin WebUI locally with realistic showcase data
SHOWCASE=1 node Tools/AdminPreview/server.js

# Run WebUI contract tests
node --test Tools/AdminPreview/webui_unit_tests.mjs

# Run the Playwright browser regression suite (Chromium + WebKit)
cd Tools/AdminPreview/regression && npm ci && npm test
```

For the nested `UpdateEngine` Swift package only:

```sh
cd Sources/UpdateEngine && swift test
```

[CI and manual diagnostics](TechnicalDebt/CI.md) lists pinned versions, locked commands, runner costs and artifact retention. For Finder metadata errors while signing package tests, use a fresh local build directory with `swift test --scratch-path "$(mktemp -d)" --force-resolved-versions` inside the package. Keep generated build products out of synced folders.

### Testing the Apple Intelligence Shortcuts

On macOS 27 or newer, use a build signed with an Apple team identity for the live test. The local self-signed Debug certificate has no team ID and can cause App Intents registration to fail. Leave the development Keychain and any deployed bot isolated from the test.

Open **Settings → General → Set Up Shortcuts**. Add the three v2 profiles and run **Test & Authorize Shortcuts**. SwiftBot checks that each response names the synthetic product. The original profiles could lose their input, so SwiftBot leaves them installed and uses only the v2 names. The on-device fallback remains available on supported Macs. To display the app logo, open each v2 workflow in Shortcuts, click its icon and choose the SwiftBot app icon.

After changing `Tools/Shortcuts/build_profile_shortcuts.py`, run the generator and `python3 Tools/Shortcuts/test_profile_shortcuts.py`. Validate and sign each XML file for sharing with its matching name, then replace the three signed resources in `Sources/SwiftBot/Resources/Shortcuts`. Test with synthetic notes and verify the product, version and changes in the output.

## Dependencies and notices

Keep app pins in the Xcode workspace lockfile and standalone tests in `Sources/UpdateEngine/Package.resolved`. Use locked resolution for verification. Review changes to both graphs, bundled frameworks and their license inventories. The local UpdateEngine library provides Patchy sources, parsers and stores. Scheduling, credentials and Discord delivery remain in SwiftBot.

After resolving packages, run `python3 scripts/generate_third_party_notices.py --check`. For approved dependency updates, regenerate without `--check`, inspect the diff and run `ThirdPartyNoticesTests`. Verify the libdave wrapper inventory at the exact pinned revision, including libdave, mlspp, nlohmann/json and OpenSSL.

### Bundled cloudflared

The arm64 executable ships with the app for offline availability. The [2026.12.2 upstream Darwin arm64 archive](https://github.com/cloudflare/cloudflared/releases/download/2026.12.2/cloudflared-darwin-arm64.tgz) matched the bundled file on 2026-12-21. SHA-256 values follow.

| File | SHA-256 |
|---|---|
| Upstream .tgz | `9a01239dc2fbdb1af4b7ea7230db612069ae2e6a2ca4466ee70e18b04b7156e3` |
| `Sources/SwiftBot/Resources/cloudflared` | `fc141a98e7ea45a691b9c5b72fde614b1e5f17bf4ae3e499084a8da6d6595082` |

For an approved update, download the matching Darwin arm64 release into a temporary directory. Check its published digest with `shasum -a 256`, inspect the archive and extract the executable. Check `file`, `--version` and its hash before replacing the resource. Keep its executable bit, update this record and notices, rebuild, and verify the bundled copy. Run `scripts/validate_sparkle.sh` during release preparation. Review [ShipHook ownership and beta publishing](../Website/README.md#release-ownership) first.

## Apple silicon archives

Run the archive from the repository root. The app and speech service target
arm64, but Xcode can still build Swift package dependencies for Intel.
KokoroCoreML uses Swift's `Float16`, which is unavailable on Intel Macs.
Pass [SwiftBotArchive.xcconfig](../SwiftBotArchive.xcconfig) to the entire build
so the same architecture applies to those packages.

```sh
XCODE_XCCONFIG_FILE=SwiftBotArchive.xcconfig \
  xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Release \
  archive -archivePath "$TMPDIR/SwiftBot.xcarchive"
```

In ShipHook, keep `XCODE_XCCONFIG_FILE` set to `SwiftBotArchive.xcconfig` in
SwiftBot’s **Advanced Build Settings → Environment**. The relative path works
in both the release checkout and isolated preview checkouts.

## Repository layout

| Directory | Contents |
| --- | --- |
| [Sources/SwiftBot](../Sources/SwiftBot/) | Native SwiftUI console, Discord gateway/REST runtime, admin server, and SwiftMesh |
| [Sources/SwiftBot/Resources/admin](../Sources/SwiftBot/Resources/admin/) | Vanilla HTML/CSS/JS WebUI for admins and the member portal |
| [Sources/UpdateEngine](../Sources/UpdateEngine/) | Nested Swift package powering Patchy update detection |
| [Tests/SwiftBotTests](../Tests/SwiftBotTests/) | App unit and integration tests |
| [Tools/AdminPreview](../Tools/AdminPreview/) | Local WebUI preview server, fixtures, component gallery, and Playwright suite |
| [Website/public](../Website/public/) | Project website, help guides, and beta Sparkle appcast |
| [docs](../docs/) | Live stable Sparkle appcast and release notes published by ShipHook |

## Further reading

- [Architecture overview](ARCHITECTURE.md)
- [WebUI design guide](WEBUI_DESIGN.md)
- [SwiftMesh reliability](SWIFTMESH_RELIABILITY.md)
- [AI developer guide](AI_GUIDE.md)
