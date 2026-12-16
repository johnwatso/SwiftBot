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
