# SwiftBot 2.0 merge readiness — 11 December 2026

Reviewed `SwiftBot_2.0` at `548054f` against freshly fetched `origin/main`
at `c66e8d7`, plus the local release-note and build-number changes. Ruru's
incomplete beta workflows are accepted limitations for this review.

## Release notes

- Labelled Ruru integration and Preferred Primary as beta, documented incomplete
  setup/enrollment/failover/return and outstanding live two-Mac validation, and
  removed the promise of completed automatic return scheduling.
- Refreshed `CURRENT_PROJECT_VERSION` to `2026121023` using Auckland time at
  the edit, and regenerated the Xcode project. Marketing version remains `2.0`.
- ShipHook Developer.app identifies GitHub and Sparkle on `origin/main` as the
  publish destination and reads the release commit from GitHub. No release,
  remote build, publish request, commit, push, or merge was triggered.

## Merge blockers

1. **P1 — A failed Keychain write persists a webhook secret in ordinary JSON.**
   `AutomationWebhookVault.seal` in `Sources/SwiftBot/Services/AutomationStore.swift`
   leaves `webhookUrl` intact when `store` returns false. `upsert` accepts that
   result and `saveNow` encodes it into `automations.json`. The execution journal
   retries the same sealing operation and can also encode the inline URL. Both
   files are eligible for mesh snapshots. This violates the Keychain-only boundary
   and the release notes' credential-storage promise. A locked or unavailable
   Keychain must reject the new save/execution rather than fall back to plaintext;
   failed migration must preserve the original file without propagating the
   unsealed secret. Add failure-path coverage before merging.

   Confirmed with the unmodified `AutomationStore.swift` compiled in an isolated
   temporary harness with minimal model stubs and `KeychainHelper.save` forced
   to return false: the saved JSON decoded back to the fixture secret URL.
   This did not touch the real Keychain or app data. Existing XCTest's in-memory
   Keychain always succeeds, so its success-path tests do not cover this failure.

2. **Integration — Git cannot merge the branch into current main cleanly.**
   A read-only `git merge-tree --write-tree HEAD origin/main` found conflicts in
   `Sources/SwiftBot/AdminWebServer.swift`,
   `Sources/SwiftBot/Resources/admin/index.html`, `project.yml`, and
   `SwiftBot.xcodeproj/project.pbxproj`. Resolve these while preserving the recent
   security fixes and 2.0's runtime/UI behavior, retain marketing version `2.0`,
   regenerate from `project.yml`, then validate the resolved merge result.
   The current checkout was not merged or conflicted by this check.

3. **Validation — Bundled cloudflared and its notice disagree.**
   `THIRD-PARTY-NOTICES.md` still records `2026.10.7`, while commit `548054f`
   replaced the binary with `2026.12.0`. The full test run fails
   `ThirdPartyNoticesTests.testCloudflaredNoticeMatchesTheBundledBinary` at
   `Tests/SwiftBotTests/ThirdPartyNoticesTests.swift:83`. Refresh the notices
   using `scripts/generate_third_party_notices.py`, review the generated diff,
   and rerun the affected suite before merging. No notice fix was included in
   this release-note edit and blocker review.

## Sparkle and rollout limits

- The live stable feed advertises `1.27.8` (`2026120122`); this branch's checked-in
  feed is still `1.27.7`. The simulated ordinary merge correctly retains main's
  `1.27.8` feed and newer 1.x release notes. Preserve that history when resolving
  the merge. Do not manufacture a 2.0 enclosure or signature: ShipHook owns the
  published feed and must produce those from the real release artifact.
- `scripts/validate_sparkle.sh` passes with the expected prepublication version
  mismatch warning. The configured feed URL and public key are intact, the old
  stable enclosure is reachable, the beta feed is empty, and bundled cloudflared
  is current at `2026.12.0`.
- Real browser OAuth/passkey sign-in, unattended Sparkle installation, native
  accessibility/appearance review, live Discord automation delivery, and physical
  two-Mac drills are not established by these local checks. The roadmap retains
  those rollout checks. Ruru remains an accepted beta limitation.

## Local validation

- XcodeGen regenerated only the intended build-number settings.
- Admin inline JavaScript: both scripts passed `node --check`.
- Working-tree whitespace check: passed.
- Debug app build: passed with Xcode 27.0 using a fresh DerivedData directory.
  Built Info.plist verified as `2.0` / `2026121023`, with the expected
  `SUFeedURL` and `SUPublicEDKey`. Build emits repository lint/compiler warnings;
  this review does not establish a warning-free baseline.
- Full Debug Xcode test suite: **985 tests, 1 failure**, in about 64 seconds
  of XCTest execution. The sole failure is the cloudflared notice mismatch
  above; result bundle: `/tmp/SwiftBot-2-readiness-tests.xcresult`.
- Distribution signing, notarization, and publishing were not attempted; those
  remain with ShipHook. The conflict-resolved merge result still needs validation.
