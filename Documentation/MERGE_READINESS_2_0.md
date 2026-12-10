# SwiftBot 2.0 merge readiness — 11 December 2026

## Follow-up status

The three blockers identified against `548054f` are fixed on `SwiftBot_2.0`.
`origin/main` at `c66e8d7` was merged **into the feature branch** in `42bd662`;
the fixes and regression tests are committed in `fdad296`.
At the user's request, local `main` was subsequently fast-forwarded from
`c66e8d7` to `96715f6` (`SwiftBot_2.0`). `origin/main` remains at `c66e8d7`.
No push, deployment, restart, or publish was performed. Ruru remains an
accepted beta limitation in the release notes.

## Blocker fixes

1. **Webhook Keychain failure:** sealing now throws instead of returning an
   inline secret. Failed edits preserve the previous rule and credential;
   failed legacy migrations preserve their source files and block mutations
   until retry. Checkpoint writes and execution admission fail before effects.
   Partial per-rule Keychain writes are rolled back. Mesh export and import
   reject unsealed URLs, so a legacy file cannot leak through replication.
   Web edits report failure instead of returning success after a Keychain error.
2. **Main integration:** resolved the admin server, WebUI and version/project
   conflicts, keeping the 2.0 runtime ownership UI, a single copy of each
   security helper/test, marketing version `2.0`, and build `2026121100`.
   XcodeGen regenerated the project. Main's stable feed and updated 1.x release
   notes are retained. `origin/main` is now an ancestor of the feature branch.
3. **Cloudflared acknowledgements:** regenerated notices using the pinned
   package checkouts. They now match the bundled `2026.12.0` binary.

Full-suite validation also exposed an intermittent Rewind backup-exclusion read.
URL resource caching could return the previous flag immediately after a toggle.
The getter now clears that cached property; a regression exercises sequential
changes within one actor turn.

## Passkey notification investigation — still open

- The first screenshot says **Passkey Updated** and names `discord.com`, with
  a username change. The second shows a separate `swiftbot.roon.nz` passkey
  entry, created 4 October 2026 and modified today. These screenshots alone do
  not identify why the notification repeats.
- The user reports it also occurs with SwiftBot's own passkey button, but is
  unsure which domain that particular notification names. A fresh expanded
  notification immediately after that flow is needed to distinguish the sites.
- Read-only SSH inspection confirmed JohnStudio is running `1.27.8`
  (`2026120122`). Its persisted audit log includes a successful **Passkey**
  login, separately from **Discord OAuth** logins. The recent system log had
  no matching passkey/OAuth events. No credentials were read or altered.
- The deployed and branch web pages issue no credential-update signals.
  The actual JavaScript handler was exercised in a controlled VM for success
  and cancellation: it uses `navigator.credentials.get`, contacts only
  SwiftBot's login endpoints, and does not create a passkey or navigate to
  Discord. The server refreshes/rechecks Discord authorization server-side.
- Signed WebAuthn tests verify SwiftBot's relying-party hostname, reject an
  assertion from `https://discord.com`, and exercise normal login and replay
  rejection. No speculative authentication change or credential reset was
  made; the Apple Passwords notification is not claimed fixed.

## Validation

- Focused Xcode suites: 96 tests passed, covering automation recovery and the
  new Keychain-failure cases, WebUI authorization, passkeys, notices and mesh
  snapshots. An additional snapshot integration test was added afterwards.
- First full rerun: 993 tests, one intermittent Rewind backup-exclusion failure.
  That test subsequently passed five repetitions; the cache fix and a regression
  were added before the final full run.
- Final full Debug Xcode run at `fdad296`: **994 passed, zero failures, zero
  skipped**. Result bundle: `/tmp/SwiftBot-2-validated-fixes-tests.xcresult`.
- Notices generator `--check`: passed.
- JavaScript passkey handler success/cancellation checks: passed.
- Working-tree whitespace check: passed.
- Built Info.plist: verified `2.0` / `2026121100`, with the expected Sparkle
  URL and public key. The validated feature-branch app tree is now on local main.
- Sparkle validation: passed with the expected prepublication version warning.
  The stable feed is `1.27.8`, its signed enclosure is reachable, the beta feed
  is empty, and the bundled cloudflared version is current.
- Follow-up sign-in styling: the passkey action now matches Discord's button
  dimensions and rounding, using a glass surface and a fingerprint icon. The
  390 × 844 preview was visually checked. Authentication behavior is unchanged;
  final focused WebUI/passkey tests passed.

## Release boundary

ShipHook Developer.app identifies GitHub and Sparkle on `origin/main` as the
publish destination and reads the release commit from GitHub. ShipHook retains
signing, notarization and publishing responsibility. The stable feed remains
`1.27.8` (`2026120122`) until ShipHook publishes the actual 2.0 artifact; no
new enclosure or signature was fabricated. The app's feed URL and public key
must remain intact. Real browser/device passkey behavior, unattended Sparkle
installation, accessibility/appearance review, live Discord automations and
physical two-Mac drills remain rollout checks; local tests do not establish them.
