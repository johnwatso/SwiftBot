# SwiftBot voice and libdave-swift 5.0.0 candidate

Review date 16 December 2026. SwiftBot base `f63b873d` plus the existing working changes, including local Ruru development. Library base `047af4f`, local candidate `941970ae084ff8116e75057a6f00a7eb484a2550` on `local/dave-remediation`. No release, tag, push or deployment. On 21 December 2026 an anonymous Git fetch of this exact revision succeeded. The app resolves it via the project lockfile. This check establishes source availability only.

## Evidence and decisions

Reviewed [PR 1](https://github.com/johnwatso/libdave-swift/pull/1), its [32-file diff](https://github.com/johnwatso/libdave-swift/pull/1/files), four open review threads and the commits for hardening (`1065b5f`), pinned time (`7b6cfa3`) and the replacement archive (`1270224`). No later commit on upstream main at inspection. The [PR checks](https://github.com/johnwatso/libdave-swift/actions/runs/49698412587) passed build/test, sanitizers and native integration. The release metadata job was tag-only. Those results cover the PR. The local candidate still needs its own CI run.

| Concern | Finding at merge | Candidate behavior |
| --- | --- | --- |
| [Departure](https://github.com/johnwatso/libdave-swift/pull/1#discussion_r4939676042) | Strict verification immediately compared the reduced authorized set with the previous MLS epoch. A legitimate departure could kill the session before processing Remove. | Gate on receipt. Only previously authorized departing members may be pending removal. Drop their receive contexts and fence every sender generation derived so far. Check the complete new MLS roster and require a newer authorized generation. A signed removal test verifies remaining peers can communicate. |
| [Reset](https://github.com/johnwatso/libdave-swift/pull/1#discussion_r4939734318) | Reproduced missing revision 1 after internal epoch-one preparation. | Preserve the host snapshot through internal epoch-one and invalid-transition recovery. Explicit reset and new configuration clear authorization. ID zero can start a new group after a previous initialization. |
| [Frame size](https://github.com/johnwatso/libdave-swift/pull/1#discussion_r4939676048) | Reproduced rejection of 65,547 ciphertext bytes for a 65,535-byte clear frame. | Bound ciphertext separately using the pinned native framing allowance. Validate allocation size, bytes written and decoded clear length. Keep the clear limit unchanged. A frame of this size tests Core boundaries, not Discord packet delivery. |
| [Native provenance](https://github.com/johnwatso/libdave-swift/pull/1#discussion_r4939676025) | The final PR replaced the developer archive. The runner archive still embeds absolute paths. Its recorded notice digest was stale. | Map source paths, fix the OpenSSL installation prefix, verify every source hash before extraction and reject reused work directories. Check the target, header, provenance, SBOM, licenses, notice digest and complete file manifest. Two builds matched across different paths on one Mac. |
| Roster revisions | Daybreak already binds membership and revision in replay identity and rejects stale or conflicting input. SwiftBot 4.0.0 integration had no equivalent end-to-end binding. Internal reset broke continuity. | One authenticated gateway snapshot per connection. Mutate atomically, increment only on changed membership, install before MLS and supply revision on every Proposal, Welcome and Commit. Duplicate membership events have no effect. |
| Transition ordering | The PR already prevents a delayed older Execute from replacing a newer activation. A separate native test reproduced early Execute authorizing old-key encryption while waiting for its Commit. An ignored Commit and rebuilding a live sender also present stale-state or nonce risks. | Keep the old sender until Execute only when authorized. Block on unmatched Execute, even with an active ratchet. Require newer local ratchet generations, handle ignored Commit as failure and refuse active encryptor rebuild. A staged transition also has a host deadline while the prior key remains usable. |

## Operational invariants

The integration follows [Discord voice v8](https://docs.discord.com/developers/topics/voice-connections) and the [DAVE whitepaper](https://daveprotocol.com/). Confirm interoperability on Discord before rollout.

- SwiftBot owns one active voice pipeline. The authenticated Voice gateway supplies membership. Neither main-gateway presence nor a claimed MLS roster can add authority. JSON and binary messages share a wrapping sequence cursor. Ignore replays, reconstruct on gaps and retain the cursor for Resume. The serialized callback queue has a 64-event bound. Dropped connection generations cannot authorize new output.
- `VoicePlaybackService` is the integration boundary. The coordinator owns cryptographic readiness, ratchets, replay identity and the acknowledged outbox. Host gates cover pending callbacks, removal and reconnect. The production gateway requires DAVE, including silence packets. Tests explicitly simulate legacy transport-only negotiation separately. New native owners suppress the default stdout sink. An explicit Core log sink must be treated as sensitive.
- The configured bot user ID selects a persistent signing identity. Routine reconnects destroy ephemeral MLS, encryption and transport state but preserve this identity. Keep the native key directory private, outside exports and cluster snapshots. Follow the library’s [identity lifecycle](https://github.com/johnwatso/libdave-swift/blob/047af4f3f54669bb9f832414c2e3b9da9bf3735f/SECURITY.md) on logout or account replacement. No cross-host signing-key replication or automatic key deletion was introduced.
- Normal encrypted rekeys can stage while the current key remains authorized. The receive side may prepare first. A verified sole-member reset can wait silently. A new participant must restart progress checks. Multiple outstanding departures that cannot be reconciled with a verified epoch can still require a clean rejoin. This is a deliberate availability tradeoff.
- WS and UDP writes check the Discord output grant. Regrant after demotion cannot revive an old generation. Reserve RTP sequence and transport nonce together before suspension. Previously submitted network writes cannot be withdrawn. Swift actors serialize the wrapper. Direct Core callers must serialize their own handle access and must never reconstruct a sender from the same key material.
- Try one eligible in-place resume, with a five-second confirmation timeout and a 30-second stability window. Retry retained outbox bytes up to three times. Full reconstruction leaves the old session, waits for the main gateway and reacquires connection data. Use 1, 2 and 4 seconds with ±20% jitter. Restore the budget after 30 stable seconds. The existing five-minute circuit breaker limits automated re-entry. Policy failures, missing mandatory DAVE, external-sender conflicts and terminal gateway codes stop automatic recovery. A native call stuck inside C++ cannot be forcibly interrupted. Deadlines revoke host authority before awaiting cleanup.
- Announcer discards stale render, playback and prefetch results after explicit queue clear. A late media-ready event cannot release an owner pause. Keep the bounded recovery queue. Measure queue age and time to first packet during canary testing. Check for partial utterance repeats before changing retry policy. Avoid reconnecting healthy sessions on a timer. Soundboard preview runs in the web player and needs separate browser coverage.
- Inspect the existing voice log and exported transport diagnostics for generation, handshake, active and pending IDs, version, revision, counts, outbox, resume attempts and outcomes, failure code and origin. Repetitive DAVE error lines are throttled over two seconds. Native free text, raw event details and participant lists are omitted. SwiftBot is send-only. Its export explicitly marks decryption unavailable. In receiving integrations use the library's per-peer decryptor statistics. Never attach credentials, voice server payloads, key material, MLS messages or audio to an issue.

## Reproducing validation

Use the library's pinned helper from the native integration build. This machine used the second Xcode 27 native build’s helper and the first build’s verified archive. The helper is never included in SwiftBot. Local Xcode validation used a process-scoped Git URL rewrite to the sibling repository and its exact commit, with system SCM. No persistent Git configuration was changed. For a clean local resolution before publication, run this from SwiftBot with the sibling library already at the indicated revision.

```sh
(
  set -e
  library="$(cd ../libdave-swift && pwd)"
  test "$(git -C "$library" rev-parse HEAD)" = 941970ae084ff8116e75057a6f00a7eb484a2550
  export GIT_CONFIG_COUNT=1
  export GIT_CONFIG_KEY_0="url.file://$library.insteadOf"
  export GIT_CONFIG_VALUE_0=https://github.com/johnwatso/libdave-swift.git
  xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -scmProvider system -resolvePackageDependencies
)
```

For tests, put a verified copy of the helper outside macOS-protected Documents, in a private temporary directory. An absent helper skips the native test. Require the executed case in release CI.

```sh
# From libdave-swift, after building the pinned helper
export DAVE_EXTERNAL_SENDER_HELPER=/absolute/path/to/dave_external_sender_helper
Scripts/verify-native-provenance.sh
python3 -m unittest discover -s Tests/Scripts
swift test
swift test -c release
ASAN_OPTIONS=detect_leaks=0 swift test --sanitize=address
TSAN_OPTIONS=halt_on_error=1 swift test --sanitize=thread -Xswiftc -DDAVE_DEFAULT_ACTOR_EXECUTOR

# From SwiftBot, with the candidate available to Xcode
export TEST_RUNNER_DAVE_EXTERNAL_SENDER_HELPER="$DAVE_EXTERNAL_SENDER_HELPER"
xcodegen
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug -destination 'platform=macOS,arch=arm64' build
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug -destination 'platform=macOS,arch=arm64' test
bash scripts/validate_sparkle.sh
```

## Local results

Tested with Xcode 27.0 (27A266a) on Apple Silicon. No live Discord, real handover, WAN fault injection, saved production MLS trace or signed distribution test was performed.

| Layer | Evidence |
| --- | --- |
| Library | Release build passed. A separate Swift 5.9 manifest consumer linked and ran against both the checkout and a fresh resolution of the pinned revision with the dependency cache disabled. Debug, Release, ASan and TSan each ran 109 XCTest cases, 108 passed and the optional captured-session replay skipped. Sanitizers cover the wrapper with the shipped static archive. TSan used the CI executor setting. ASan leak detection was off. |
| Native integration | Real local MLS groups through five members, authenticated epoch changes, early and delayed Execute, signed Remove and large media round trips. Separate churn tests exercise 600 session lifecycles, 600 cryptor cycles and 150 coordinator reconnects. Deterministic malformed inputs and generated event sequences are included. These checks do not rule out all native leaks or C++ races. |
| Native packaging | Seven packaging tests passed, including a program that calls the version function in the static library. A separate disposable fixture verified rejection of a modified archive, duplicate checksum entry, stale notice, changed C header, unlisted file and symlink. Shipped arm64 slice, metadata pins, header, manifest and inventory checks passed. SHA-256 of the archive was `775e3f0c9ac8f97bdf35c9aff3a7cb567dc9faea0b7f969e2234bf4b982699cf`. A repository manifest detects drift but cannot authenticate a malicious replacement of both manifest and archive. |
| SwiftBot | Debug and Release arm64 builds passed. All 1,111 Debug XCTest cases passed with the rebuilt peer enabled. The preceding wrapper candidate also passed ten repetitions each of four targeted cases. They cover the real encrypted loopback, overlapping send nonces, output revocation/regrant and the resume budget. The loopback uses mocked gateway and UDP, injects a failed Commit/Welcome write and a duplicate proposal, checks identical retry bytes, decrypts transport and DAVE for one Opus packet and five silence packets and observes the departure gate. |
| Browser | Before the native refresh, 18 admin unit tests and all 190 browser tests passed on the final run. Two earlier full runs had intermittent WebKit fixture failures in Game Tracker and the admin shell. The shell file also passed all 18 tests in isolation. Soundboard uses a generated local WAV and an intercepted fixture request in Chromium and WebKit. It checks playback progress, switching and stopping. No real Discord sound was played. |
| Updates | Both app bundles and generated settings agree on 2.1.0 (2026121618). Verified the feed URL, public key and updated notices in both builds. Sparkle validation passed, including the public key, reachable stable enclosure and bundled cloudflared 2026.12.0. The signed stable feed remains at 2.1.0 (2026121416). Only ShipHook should update it with a real artifact. |

## Migration and release gates

1. Keep the paired checkout available. Version 5.0.0 reflects source and behavior changes. The starting SwiftBot checkout pinned 4.0.0. In each consumer install `DiscordDaveRosterSnapshot` with `updateDiscordRecognizedRoster` before processing membership messages. Pass the current revision into all MLS paths, including low-level transition helpers. Handle missing, stale and conflicting revisions, inspect failed state even on nonthrowing results, and replace active sender rebuild calls with fresh MLS establishment. Review changed error switches and disable any raw native logging.
2. Repeat the native comparison on a separate Apple Silicon runner. Use Xcode 27.0 (27A266a) with macOS SDK 27.0 (26A425), `Scripts/build-native-framework.sh --reference` and `Scripts/compare-native-frameworks.py` in the library checkout. The two local builds used different checkout paths, six versus four jobs, and verified cached versus freshly downloaded source archives. Every framework file matched. OpenSSL 3.5.10 LTS replaces 3.0.7. Review the [upstream release policy](https://openssl-library.org/policies/releasestrat/) and patch releases regularly. Require fresh compatibility tests, provenance, licenses, SBOM and byte comparison on each update.
3. Run all CI including the native helper on the approved revision. Record the release date when it is known, repeat checks on any new commit, and tag plain SemVer `5.0.0` only on the approved revision. Verify release metadata before announcing it. Keep SwiftBot pinned to a tested SHA or retest the exact tag.
4. Integrate the SwiftBot changes with the existing Ruru work and the two upstream SwiftBot commits through `b43314f2`. The voice grant depends on the working tree's `DiscordWritePermit`. The December 21 checkout pins the remote Ruru revision in `project.yml` and the workspace lockfile. Regenerate with XcodeGen, resolve from a clean machine without a local URL rewrite, check notices, rerun tests and verify the signed Release archive and Sparkle settings.
5. Conduct the controlled Discord checks below. Only after explicit rollout approval, start with one guild and one active host. Watch recovery exhaustion, key transition duration, queue age, missing or duplicate audio and ownership changes before expanding.

### Manual Discord checklist

- [ ] Join and leave a private test channel normally. Test joining alone, adding one listener and returning to solo. Validate first speech, last word and subsequent silence after each change. Record counts and transition IDs only.
- [ ] Churn two to five listeners during continuous short announcements. Include a quick leave/rejoin of one account. Check that ordinary removals rekey without unnecessary teardown and remaining peers hear the next read. Check no audio leaves during a missing authorization.
- [ ] Interrupt the voice socket briefly, then force a nonresumable interruption. Test network changes, sleep/wake, an idle period over 20 minutes, and cancellation during backoff. Check buffered events on Resume, including a departure during the outage. Verify a single reconstructed session, fresh identity data and a bounded stop when recovery fails.
- [ ] Exercise failed transitions and refused negotiation in a controlled test harness. Confirm the host blocks audio and exports the correct typed failure. Inspect the timing of peer removal versus buffered gateway replay. Confirm no DAVE downgrade, plaintext fallback or duplicate owner.
- [ ] Exercise TTS render failure, recovery mid-utterance, queue clear, manual hold, immediate channel switch, overlapping messages and browser Soundboard preview. Compare listener reports with queue and first-packet timing. A UDP send alone cannot prove remote playout.
- [ ] Demote or expire the active host while speaking and again during backoff. Confirm the standby emits nothing until elected. Regrant the former host and verify no old packet or announcement is replayed. Check for a single active owner and a clean disconnect on shutdown.

### Rollback

Stop automated joining, disconnect voice and clear pending reads before changing binaries. Keep the last verified application and matching dependency graph together. For a source rollback restore the previous voice implementation, XcodeGen settings and lockfile as a unit. The original library pin was `7f056a048207dd3c6272a4cf4b120d56988bdc74` (4.0.0). Preserve unrelated local changes. Never transplant MLS state, reuse transport counters or downgrade encryption to make an older build connect. If the prior build lacks the required security guarantees, keep voice disabled while the rest of the bot runs. Rejoin from fresh gateway data after validating the replacement. Publication or deployment requires separate approval.
