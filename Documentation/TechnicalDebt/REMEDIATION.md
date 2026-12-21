# SwiftBot remediation report

Local integration branch `codex/remediation` started at clean `main` commit `5de65baa` on 21 December 2026. This report covers all 26 findings. The audit described an earlier working tree. Decisions below use the checked-in sources, generated app and observed tests. The branch was pushed for [draft PR #23](https://github.com/johnwatso/SwiftBot/pull/23). Main, infrastructure, release version numbers, feeds, keys, billing settings and runner registration were unchanged.

## Decisions

P0 covers data integrity and authority to write. P1 covers operational, security and build risk. P2 covers maintainability. “Scoped” means the specific risk was reduced and further changes are intentionally deferred. Owners refer to the [work allocation](#work-allocation).

| ID | Validated finding | Priority | Owner | Depends on | Status and implementation | Verification and remaining risk |
|---|---|---|---|---|---|---|
| C1 | Pages and WebUI had coverage. Native CI was missing. | P1 | CI | M7 | Implemented [routine and manual suites](CI.md), pinned tools, locked resolution, repository cache, logs and result bundles. | Routine hosted checks passed at `c8254bec`. See the PR review below. Manual suites and billing remain separate. |
| C2 | The obsolete wrapper invoked a missing package. Stable shipping already uses ShipHook. | P1 | CI, Lead | H6 | Corrected scope. Retained explicit beta support, rejected stable and ambiguous channels, checked identity and version, and used the same staged ZIP for signing and upload. | Typecheck, help, synthetic archive and mocked beta checks. No real signing, upload or publish. |
| C3 | The alleged inaccessible libdave revision is available. | P1 | Lead | None | Rejected the publication claim. Kept `941970ae084ff8116e75057a6f00a7eb484a2550`. Corrected the project comment and historical guidance. | Anonymous fresh fetch, component license inventory, locked app build and notices check. The hosted app build passed. An independent rebuild of the native dependency remains open. |
| C4 | Coupled configuration and route ownership complicate change. Size alone is insufficient to label a critical defect. | P2 | Lead, Transport | M3, H7 | Scoped. Added route contracts first, 13 typed handler groups, separate payloads, and static, automation, Announcer, Patchy, Game Tracker and Sweep dispatch functions. Kept one actor and existing access gates. | All 169 literal method and path pairs retained, auth and bundle tests passed. Other routes and backing closures remain in the server. Split them feature by feature under contract tests. |
| C5 | App and package did compile separate implementations. | P1 | Lead | H7 | Consolidated in the local UpdateEngine library, linked from Xcode. Preserved Apple, GitHub, Steam, NVIDIA, Intel and AMD, cache identities and JSON stores. | Package and app suites passed. Live vendor responses can change. Keep representative offline fixtures current. |
| H1 | Webhook delivery lacked the lease permit at the transport boundary. | P0 | Lead | None | Fixed. Capture the generation before DNS, retain public HTTPS and no-redirect controls, and send with the original permit outside the REST replay loop. | Revocation and regrant during resolution made zero requests. A 429 made one. No client can recall an accepted write. |
| H2 | Keychain errors could be interpreted as missing data or successful writes. | P0 | Lead | None | Fixed primary paths. Preserve OSStatus, update in place, verify migrations, invalidate failed caches, persist grants, signing keys and sessions before accepting changes, and mark failed revocations. | Injected denial, readback, replacement, logout, signing and legacy retry tests. Individual Keychain items and filesystem writes cannot commit as one transaction. Test real account lock/unlock on a disposable Mac. |
| H3 | Read failure could reset configuration. ACME could crash or ignore permission errors. | P0 | Lead | H2 | Fixed. Distinguish absence, stop unsafe saves and startup, recover the import journal first and prevent early termination flushes. Propagate permission failures and validate the ACME environment URL. | Interrupted scrub and seed, malformed files, missing settings, stale shutdown and reload tests. No live certificate issuance. Restore inaccessible files before restarting. |
| H4 | 37 tracked conflict copies, including two stale projects. | P1 | Lead | None | Resolved. Compared each copy. Removed 31 byte matches, four superseded project and lock files and an older demo. Preserved unique [2.0 prose](../Archive/SwiftBot-2.0-prepublication.html). Removed duplicate exclusions and bundle cleanup phase. | Regeneration, Debug build, tests and bundle scan. A synced working folder can still create new conflicts. |
| H5 | Mutable actions were a risk. Immutable Swift pins are intentional. | P1 | CI, Lead | C1 | Pinned actions, restricted token access and preserved the app lockfile and Ruru, WebAuthn and libdave revisions. Kept bounded version ranges where locked. | Verified pinned manifests and locked resolution. Revalidate hashes on deliberate upgrades. |
| H6 | Documentation drifted from the actual Sparkle URL. | P1 | Lead, CI | None | Corrected to `https://swiftbot.dev/appcast.xml`. ShipHook owns `docs/appcast.xml`. Pages overlays docs onto the site. Beta and older notes stay in Website. | Live feeds and 2.2.5 notes byte-matched. Built plist matches. Release check rejects already published build as expected. |
| H7 | Coverage gaps were real but filename searches missed behavioral tests. | P1 | All | None | Added fixture coverage for transitions, output, credential failures, interrupted startup, shutdown, process cleanup, Apple feeds, media accounting and access policies. Replaced selected sleeps with explicit renewals and expired deadlines. | XCTest, package and browser results below. Retained legitimate integration skips. Timing and live service behavior still need operational checks. |
| H8 | The shell still had inline behavior and duplicated CSS. | P2 | Web | M9 | Scoped. Moved shared icon work into the existing module, separated waveform calculations and consolidated confirmed duplicate or unused rules within the five sheets. | 156 visual comparisons, both engines and startup limits. Expressions retains editor state locally. Further splitting needs a script budget and UI evidence. |
| M1 | Filesystem, network and formatting work was mixed into views and services. | P2 | Claude, Lead | C5 | Scoped. Extracted recording scans and artwork, GitHub support, voice packet timing, Wiki infobox parsing, Sweep and Welcome models, snapshot I/O and pure map geometry. | Native suite and media counter test. Native visual review and runtime profiling remain manual. Coordinator still owns election, scheduling, discovery and replication orchestration. |
| M2 | Unsafe transfers and broad observation were present. | P1 | Lead, Claude, Transport | M1 | Scoped. Main-actor window access, atomic TTS consumption, mutex-protected regex cache, typed encoded commands, event-loop confinement and observable MediaActivity. | Swift 6 build, payload, progress and voice checks. Preserve single-owner audio buffers, serialized NIO state and locked process completion. Untyped embed payloads and other unsafe sites still need incremental conversion and sanitizer runs. |
| M3 | Framing, cookie flattening and blocked child pipes were confirmed. | P0 | Transport | None | Fixed. Shared bounded fixed-length parser for existing Network and NIO listeners. Preserve repeated cookies. Concurrent drains, cancellation, timeout and escalation for Shortcuts. | Partial, pipelined, ambiguous and oversized frames, cookie dates, large stdout/stderr, cancellation and timeout. Test a real user-approved Shortcut separately. |
| M4 | Durable terms and documented responses diverged. | P0 | Transport, Lead | H2, H3 | Fixed. Checkpoint before acceptance, block on unreadable state or pending reload, return stale-term 409, release a failed initial grant, deny ownership on unavailable or corrupt witness and enrollment reads. | Simulated restart, refusal, grant loss, handback, retry and stale term. Legacy peer-only deployments cannot guarantee exclusive ownership during partitions. |
| M5 | Debug defaults and seams differ from Release by design. | P2 | Lead | None | Retained separate development subdomain, Sparkle suppression, demo and task-local AI overrides. Corrected ownership comments. | Source inspection and Debug tests. Recheck Release on an isolated host. Enabling production integrations in Debug would undermine test isolation. |
| M6 | Silent failures and excluded production targets were confirmed. | P1 | Lead, CI | H2 | Scoped. Expanded lint, surfaced analytics, community, voice, speech, signing, persistence and replication errors. Preserve unreadable statistics and refuse unsafe drains. | Lint and injected read/write tests. Optional caches, best-effort cleanup and some compatibility wrappers still use fallbacks. Review by consequence. |
| M7 | Sanitizer schemes were nonexistent. Target-level Swift settings override project defaults. | P1 | CI, Lead | None | Use the real SwiftBot scheme and sanitizer flags with separate outputs. Preserve installed bundle IDs, Keychain namespace and framework identity. | Script syntax and stub failures checked. Real ASan and TSan pending. Identity changes need a separate signed migration. |
| M8 | Missing website source and a large bundled executable were real. | P2 | CI, Lead | None | Restored exact Tailwind generation and documented cloudflared provenance. Kept the offline binary and referenced evidence. | CSS and upstream executable byte comparisons. LFS migration would affect checkout and release environments. Reverify each approved upgrade. |
| M9 | Unsafe interpolation and account-scoped timers needed work. | P1 | Web | None | Escaped dynamic IDs and labels, required same-origin media paths before appending tokens, corrected accent contrast and moved shell and feature timers to lifecycle cleanup. | Hostile ID and URL fixtures, logout, expiry, navigation, theme and performance tests. Dynamic styles still exist for data-dependent rendering. |
| M10 | Outdated guidance and missing notice assertions. | P2 | Lead, Web | C5, M4 | Updated agent, architecture, recovery, release and design guidance. Archived older [roadmap entries](../ROADMAP_HISTORY.md). Assert SwiftCBOR and Swift Log too. | Notices generator and bundled tests passed. Older history describes its original date. |
| L1 | Unconditional debug output and undocumented cancellation. | P2 | Lead | H3 | Removed six mesh debug prints, handled environment input and documented expected cancellation paths. | App build, tests and source review. No blanket rewrite of literal or invariant-guarded unwraps. |
| L2 | Generated artifacts and historical material obscured active files. | P2 | Lead | H4 | Removed generated output from tracking with local originals retained, added targeted ignores and archived older reports. Kept historical player code and active export routes. | Checked references and preserved history. No broad filename ignore, export API removal or Git history rewrite. |
| L3 | Partial serving checks, unused preview and polling were confirmed. | P2 | Web, Lead | H8 | Serve-test 28 linked JS modules plus lazy Activity, remove unused preview, skip renderer watches for deterministic fixtures and losslessly compress fallback artwork. | AdminWebCopyTests, image comparison and preview fixtures. Recheck asset inventory whenever scripts change. |

## Architecture and repository measurements

Compared `5de65baa` with `a05e3cbf` before final report edits. Tracked sizes are sums of blob lengths from `git ls-tree -rl`, including each tracked copy. Lines use physical lines, including comments and blanks. Swift token counts exclude line comments and are indicators, not compiler diagnostics. Duplicate deletion affects these counts. Browser JS includes bundled vendor files.

| Measure | Before | After |
|---|---:|---:|
| Tracked paths | 1,351 | 1,323 |
| Tracked bytes | 109,534,609 | 102,062,430 |
| Finder conflict paths | 37 | 0 |
| App Xcode projects | 3 | 1 |
| UpdateEngine implementation trees | 2 | 1 |
| Swift files / lines under Sources, including nested package | 239 / 120,635 | 238 / 115,874 |
| Swift lines under Sources/SwiftBot | 112,708 | 107,576 |
| AdminWebServer lines / configure parameters | 8,538 / 117 | 6,366 / 15 |
| Literal HTTP method and path pairs | 169 | 169 |
| ClusterCoordinator / AppModel lines | 5,170 / 1,674 | 5,114 / 1,690 |
| Persistence / BotSettings lines | 1,134 / 1,669 | 716 / 1,511 |
| VoicePlaybackService / WikiLookupService lines | 3,052 / 2,081 | 3,008 / 1,974 |
| SweepService / RecordingsView / PatchyViewModel lines | 1,736 / 722 / 324 | 1,074 / 333 / 278 |
| App `@unchecked Sendable` / `nonisolated(unsafe)` | 15 / 22 | 12 / 15 |
| App `Task.detached` / `@Published` / `try?` | 23 / 136 / 733 | 20 / 132 / 675 |
| Admin HTML lines / CSS lines / JS lines | 1,546 / 7,492 / 19,438 | 1,420 / 7,362 / 19,634 |
| Admin CSS bytes / fallback PNG bytes | 314,127 / 789,726 | 309,660 / 784,385 |
| Admin modules under js/ covered by HTTP resource list | 16 / 29 | 29 / 29 |
| Expanded SwiftLint warnings / serious violations | 127 / 2 | 123 / 0 |
| XCTest cases including skips / package tests | 1,287 / 21 | 1,316 / 22 |

The app remains an XcodeGen-generated SwiftUI application targeting macOS 26. The generic library now has one implementation. Eight source files matched exactly. The package retained additive protocol and store APIs. The shipped Steam coding keys, Apple service, product model, channel scoping and brand color were carried forward. The app supplies the color, monitoring preferences, credentials, scheduling and Discord delivery. Both consumers resolve SwiftSoup 2.13.5. The GitHub cache and ETag tests exercise branch changes, deleted branches and retry of a failed read. No vendor API calls were needed for package verification.

Admin access policy stays in the actor. The route comparison checks literal pairs, so it complements behavioral tests but cannot establish complete dynamic-path parity. ClusterCoordinator still owns mutable term, role and lease state. A durable checkpoint is a record of prior state, never a separate election authority. A wholesale actor split could introduce suspension points between checking a lease and committing a transition. Keep future discovery, job and media extractions behind the current owner. MediaActivity separates frequently updated properties without changing navigation or application coordination. No Instruments performance improvement is claimed.

## Work allocation

- **Lead, Codex** coordinated the audit, baseline, all integration and final checks on `codex/remediation`. Implemented credential storage and recovery, output permits, package consolidation, grouped admin routing, Observation, service boundaries, repository cleanup, docs, and review corrections.
- **Claude Code** used Opus via the authenticated Pro subscription in `codex/remediation-admin`. Extracted recording scan and artwork work, moved window access to the main actor and documented audio ownership. Lead reviewed the result and added atomic consumption. Remaining admin extraction moved to the lead.
- **Codex Transport** used `codex/remediation-transport` for HTTP, cookie, subprocess and term recovery work with focused tests.
- **Codex CI** used `codex/remediation-ci` for workflows, tool pins, lint coverage, sanitizer scripts, website source recovery, beta tooling and the CI guide.
- **Codex Web** used `codex/remediation-web` for WebUI safety, state and timing, styles, regression fixtures, visual comparison and asset checks.
- **Gemini** CLI was unavailable. Subscription authentication and available models could not be verified. No Gemini work or paid API fallback was used.
- **Independent Codex reviewers** inspected runtime and delivery changes separately. Review led to corrections for grant readback, token replacement, startup journal order, missing mesh seed, failed initial ownership, revoked sessions, staged credentials, ZIP identity and upload consistency. A final pass identified early shutdown writes, ambiguous standalone recovery, denied witness reads and incomplete startup on retry. The reviewer confirmed the final passive startup change in `96a9e650`. XCTest bypasses the complete production launch sequence, so manual startup remains important.

## Verification log

### Baseline and tooling

Clean local main at `5de65baa`, Apple Silicon, Xcode 27.0 (27A266a), Swift 6 target settings, SwiftLint 0.63.2. Initial CI covered WebUI and Pages. ShipHook owns stable releases. Branch protection and release prerequisites were unchanged. The generated Xcode project, target membership and lockfiles were inspected.

```sh
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug build
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug test
(cd Sources/UpdateEngine && swift test)
(cd Sources/UpdateEngine && swift test --scratch-path "$D/baseline-package")
python3 Tools/SwiftMeshWitness/test_server.py
```

The app succeeded, 1,287 cases including five skips and zero failures. Witness passed 7/7. The original nested package's existing .build folder failed code signing due to resource-fork metadata. A clean scratch path passed 21/21 before edits. The original build folder was left intact. Use a fresh `D=$(mktemp -d)` outside synced folders to repeat the scratch checks.

### Integrated checks

Commands ran from the repo root unless grouped in a subshell. The app build used the existing Xcode dependency cache. The package used a separate clean scratch tree. The app lockfile did not change. The hosted runs are recorded separately below.

```sh
xcodegen
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug -onlyUsePackageVersionsFromResolvedFile build
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug -onlyUsePackageVersionsFromResolvedFile test
(cd Sources/UpdateEngine && swift test --scratch-path "$D/baseline-package" --force-resolved-versions)
python3 Tools/SwiftMeshWitness/test_server.py
python3 scripts/generate_third_party_notices.py --check
swiftlint lint --config .swiftlint-ci.yml
node --test Tools/AdminPreview/webui_unit_tests.mjs
(cd Tools/AdminPreview/regression && npm ci && npm test)
(cd Tools/AdminPreview/regression && node --test --test-concurrency=1 access.test.cjs)
xcrun swiftc -swift-version 6 -typecheck Tools/SparklePublisher/main.swift
bash scripts/publish_sparkle_release.sh --help
bash -n scripts/soak-test-sanitizers.sh
bash -n scripts/ci-install-tools.sh
bash -n scripts/publish_sparkle_release.sh
npx --yes tailwindcss@3.4.19 -c Website/tailwind.config.js -i Website/styles/tailwind.src.css -o "$D/css-final" --minify
cmp "$D/css-final" Website/public/assets/css/tailwind.css
scripts/validate_sparkle.sh
git diff --check 5de65baa
```

- **Final app build and tests passed on the passive-start adjustment** with 1,316 cases, five skips and zero failures. Earlier integrated runs completed at 1,302, 1,304, 1,309, 1,311 and 1,316 cases. A noncopyable atomic capture and nested optional encountered during implementation were fixed before integration. The five unchanged skips cover opted-in live discovery, two Kokoro model checks and two native MLS helper cases. The pinned helper was unavailable. Retain these gates.
- Locked package 22/22, Python witness 7/7, WebUI units 19/19, bundled notices and generator check passed. Lint succeeded at 123 warnings and no serious violations with the expanded production scope. Existing compiler warnings remain. XcodeGen repeated without project drift.
- The CI agent ran actionlint 1.7.12, verified tool download checksums, reviewed action hashes and checked the pinned package manifests. Stubbed sanitizer failure propagation and shell checks passed. The native sanitizer binaries were not built or run here. Local free disk was roughly 3.3 GiB near completion. Use the isolated manual workflows.
- **The final unchanged browser suite passed 318/318** across Chromium and WebKit. Two earlier full fixture runs each passed 317/318. The first timed out waiting for the refused Expressions import error in WebKit. The unchanged test passed five isolated repeats. The second timed out during the initial WebKit navigation to the local moderation fixture. The access group passed 6/6 separately. The shell, surface and performance group passed 41/41. No test or timeout was relaxed. These observations do not establish a baseline cause.
- The existing preview server and fixture intercepted writes. Captures used `CAPTURES=<directory> node --test visual.cjs` and `node compare.cjs <before> <after> <review>` from the browser regression directory. Compared 156 captures covering desktop, phone, themes, gallery and Standby. Twelve differed, including the intended moderation contrast update and browser rendering variation. Review the supplied side-by-side gallery and repeat the PR artifact review. The measured startup was 12 API reads, 30 scripts, no surviving Overview timers and zero median retained-node and listener growth. No new control variants.
- The 17,235-byte Tailwind output matched exactly. An anonymous shallow fetch of the exact libdave revision succeeded in a temporary repository. Its tree included the third-party inventory and license files for libdave, mlspp, nlohmann/json and OpenSSL. The upstream cloudflared 2026.12.2 archive yielded the identical bundled executable. See [digests and maintenance](../DEVELOPMENT.md#bundled-cloudflared).
- Beta validation used offline synthetic archives, including one with a mismatched bundle identifier, and a mock beta flow. No production signing or upload was attempted. HTTP 200 and byte equality for the live stable and empty beta feeds and the stable 2.2.5 release notes. The generated app plist retained `com.example.swiftbot`, macOS 26.0, version 2.2.5, build 2026121922, the stable URL and the existing public key. The feed has a signature. No cryptographic verification of a new release archive was performed.
- **Expected nonzero release check**. Sparkle validation stopped at the previously published build number, 2026121922. This is an existing release-preparation condition. No version bump was requested.

### Additional local drills

After the first 1,316-case run and before the final passive startup adjustment, the following ran against the built tests. The fixtures use controlled peers and synthetic audio.

```sh
args=(-project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug -onlyUsePackageVersionsFromResolvedFile test-without-building -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO)
TEST_RUNNER_SWIFTBOT_AUDIO_ENDURANCE=1 xcodebuild "${args[@]}" \
  -only-testing:SwiftBotTests/VoicePlaybackServiceTests \
  -only-testing:SwiftBotTests/SwiftMinerE2EIntegrationTests \
  -only-testing:SwiftBotTests/MeshJobReliabilityTests
xcodebuild "${args[@]}" -test-iterations 3 -test-repetition-relaunch-enabled YES \
  -only-testing:SwiftBotTests/MeshFailoverTests \
  -only-testing:SwiftBotTests/MeshFailoverIntegrationTests \
  -only-testing:SwiftBotTests/OrdinaryStandbyTakeoverTests \
  -only-testing:SwiftBotTests/MeshPrimaryPreferenceHandbackTests \
  -only-testing:SwiftBotTests/MeshReliabilityTests \
  -only-testing:SwiftBotTests/AutomationRecoveryTests \
  -only-testing:SwiftBotTests/PrimaryStopRoleTests
```

Integration passed with 65 cases including two native helper skips. Audio recorded 2,000 reads, 20 cycles, 20 resumes, 15,000 packets and 5,000 encoded frames. Three separate recovery processes each passed 114/114. This is shorter than the hosted 20-iteration suite.

### PR review

At `c8254bec`, [SwiftBot checks](https://github.com/johnwatso/SwiftBot/actions/runs/50714134899) passed on Xcode 26.6 and Linux after correcting a Swift 6.3 isolation error in a recording test. [WebUI checks](https://github.com/johnwatso/SwiftBot/actions/runs/50714134850) passed. The hosted comparison flagged 11 of 156 captures. Four showed the intended moderation icon contrast change. The other seven showed minor rendering variation without visible layout or interaction changes.

Review reproduced a failed token replacement stopping a running bot and a failed setup save installing a draft. The fix verifies credentials and the setup file before retiring the previous identity, restores changed credentials on failure and rejects stale autosaves. Tests use the in-memory Keychain, mock Discord responses and a missing settings directory. Restart eligibility is determined before disconnect expires the Ruru lease. Normal startup still requires ownership. Check the latest PR run for the results after these corrections.

## Manual checks and release decision

**Hold production release.** Routine PR checks cover development integration. Release preparation and the following manual checks remain separate.

1. For each revision, check the routine macOS and Linux jobs and review the browser comparison artifact. Use the logs and xcresult to investigate failures. Check the included runner allowance and keep overages off. Routine native work is estimated at 15–35 macOS minutes plus 5–25 for matching WebUI changes. Leave expensive suites manual. [CI.md](CI.md) lists dispatch names, estimates, artifact locations and isolated ephemeral runner setup. No runner registration is required.
2. Use a trusted ref for the manual address, thread, recovery and integration jobs. Capture sanitizer results on a machine with sufficient disk. Run the optional discovery and model checks only on a provisioned test Mac. Use the matching external-sender helper for the encrypted voice tests per [voice validation](../VOICE_AUDIO_VALIDATION.md).
3. Rehearse startup with a locked test Keychain, unlock and restart, interruption during migration and shutdown, then coordinated takeover and handback on disposable paired hosts with a test witness. Confirm one writer, durable term advancement and no replay of accepted operations. Verify real passkey, native window and Shortcut behavior with synthetic accounts. Do not exercise destructive paths against a deployed bot.
4. Only during authorized release preparation, refresh the timestamp build number in `project.yml`, regenerate, build and inspect the archive plist and notices. Rerun Sparkle validation and resolve warnings. Check the signed archive, update installation and release notes through the established ShipHook process. Keep the stable feed under ShipHook ownership.

The local branch and four implementation branches retain their checkpoints. Temporary agent worktrees were removed after confirming they were clean. Future Ruru scheduling and Tailscale work remain separate features.
