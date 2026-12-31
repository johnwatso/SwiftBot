# SwiftBot — Engineering Priorities & Roadmap

**Version:** January 2027 (revised 2027-01-01)
**Platform:** Native macOS App (Swift + SwiftUI)
**Target OS:** macOS 26+ (Tahoe)
**Architecture Direction:** Apple-native, actor-safe, service-oriented, event-driven

> **Convention:** `~~strikethrough~~` = done, removed by design, or YAGNI-deferred. Plain `[ ]` = genuinely open. `[ ] (blocked: …)` = open but waiting on something external.

## Recent Engineering Log

### 2027-01-01 — SwiftBot 2.4.2 release preparation

- Prepared build 2027010100 from the published 2.4.1 metadata (`4e9a7e88`). The [release draft](ReleaseDrafts/2.4.2.html) covers the new [temporary management commands](TemporaryManagement.md) and Welcome Flow updates.
- Added a read-only category archive preview, with a list of affected channels and exceptions. SwiftBot checks for changes between writes and verifies the resulting permissions on every channel.
- Added separate voice Connect edits, bot role checks and support for removing ordinary roles with channel-level Create Invite access. Welcome Flow picks up role changes from Discord without a restart.

### 2026-12-31 — SwiftBot 2.4.1 release preparation

- Prepared build 2026123122 on ShipHook’s published 2.4 metadata (`14b323d4`). The [release draft](ReleaseDrafts/2.4.1.html) covers temporary management, pairing and preview checks. ShipHook owns the signed feed at publication.
- Normalise Discord list order before building and comparing a preview. Preserve role and channel positions, permission targets and masks, membership and mention settings. A bundled CLI regression exercises both a reordered response and an actual permission change.

### 2026-12-31 — Temporary access in Settings

- Choose the server and access level before starting a [30-minute session](TemporaryManagement.md). The pairing screen counts down to the code deadline. The connected screen shows the remaining session time and an End Session button.

### 2026-12-31 — Private swiftbotctl directory

- Separated the [management socket](TemporaryManagement.md) from Patchy’s existing `~/.swiftbot` folder, which can be created with mode `0755`. The app and bundled helper now use `~/.swiftbotctl/control.sock`. Settings distinguishes incorrect directory permissions from an active session in another copy of SwiftBot.

### 2026-12-31 — SwiftBot 2.4 session permissions

- Build 2026123121 supersedes the unpublished 2026123120 candidate. In `929f925c`, writable [swiftbotctl](TemporaryManagement.md) sessions need one pairing on the Mac. Preview and apply edits in Terminal. Read-only remains the default.

### 2026-12-31 — SwiftBot 2.4 release preparation

- Merged `9341db9b` with 2.3.2 (`f45be557`) and prepared build 2026123120. The [release draft](ReleaseDrafts/2.4.html) covers pairing, read-only access and local approval of edits. ShipHook owns the signed feed.

### 2026-12-31 — Temporary management access

- Working tree based on `9b12b03a`. Pair the [bundled swiftbotctl client](TemporaryManagement.md) for one server in the active Primary’s macOS Settings → Advanced tab. Review edits in Terminal. Access expires after 30 minutes or on loss of ownership.

### 2026-12-31 — SwiftBot 2.3.2 release preparation

- Prepared build 2026123114 from `905e1169`. The [release notes](ReleaseDrafts/2.3.2.html) cover Discord reconnects, SwiftMesh status and managed recovery. ShipHook owns the signed feed, currently on 2.3.1 (2026123102).

### 2026-12-31 — Gateway reporting follow-up

Distinguish connecting, reconnecting and stopped in the existing Ruru v1
component reason. Preserve the application state, credential requirement
and passive standby behaviour. The deterministic matrix covers all four
phases with and without a token on active and passive servers. Local
validation only. Live Gateway sessions and standby promotion were untouched.

### 2026-12-31 — Follow-up on intermittent Discord disconnects

- Start the heartbeat clock at HELLO. Switch routes after a failed resume, keep the replay cursor while valid and stop writes as soon as retry begins. Record safe failure categories and fresh ACK status.
- The real WebSocket regression holds an invalid session open for up to 77 seconds. Additional fixtures cover consecutive timeouts, invalidation during backoff, a stalled heartbeat send, a slow login check and delayed callbacks. These run locally with synthetic credentials. Live Discord recovery still needs observation after rollout.

### 2026-12-31 — Production recovery work under validation

- Retire a blocked Discord socket without waiting for the peer. Bound connection progress and ACK waits. Check output permission at IDENTIFY, RESUME and write dispatch. Preserve stable message nonces and record uncertain REST attempts without request details.
- Unify managed run intent, activation and candidate decisions. Retry transient Discord identity failures under a current grant, clear permission on terminal rejection, drain pending work on Stop, and keep checkpoint size, import evidence, per-peer backoff and transfer progress visible.
- Schedule independent Ruru reports against a continuous clock. Display report and local event times, distinguish active permission from connection health, and expire optional backup evidence. Explain Patchy cancellation without counting it as a provider failure.
- Local validation covers gateway replay, synthetic REST, a two-process loopback rehearsal, Xcode and browser tests. See [Discord recovery](DiscordRecovery.md). Keep the published RuruClient dependency pinned until a reviewed revision containing the retirement guard is available. A physical standby exercise with real credentials, distribution signing and production deployment remain outside this validation.

### 2026-12-31 — SwiftBot 2.3.1 stable release

- Refreshed the build number from `d3a47712` to 2026123102 for stable publication through ShipHook. The [release notes](ReleaseDrafts/2.3.1.html) cover Highlighter, Bot Profile and Sweep.

### 2026-12-29 — SwiftBot 2.3.1 release preparation

- Prepared build 2026122923 from `403de2bb` and drafted [release notes](ReleaseDrafts/2.3.1.html). The signed feed remains on 2.3 (2026122621) until ShipHook publishes the new build.

### 2026-12-29 — WebUI readability

- Restored 12px sidebar headings and improved contrast for the account handle and primary actions across accent colours. Working tree based on `012eabc5`.

### 2026-12-29 — Integration settings and details

- Trimmed connected Highlighter and SwiftMiner rows to a single timestamp when available. Connection warnings remain visible. Moved the Emoji.gg and MyInstants descriptions into their gear disclosures. Working tree based on `012eabc5`.

- Added a gear beside each WebUI integration status. Highlighter opens its editor and SwiftMiner, Emoji.gg and MyInstants expand read-only details that stay open across refreshes. Working tree based on `012eabc5`.

### 2026-12-29 — Highlighter connection status

- Started Highlighter checks with Discord readiness, retried temporary read failures once, preserved valid contact across preference edits and refreshed the open Integrations page. Working tree based on `012eabc5`.

### 2026-12-29 — Bot Profile and automatic Sweep

- Added a shared personality for AI chat, AI help intros and optional on-device Discord statuses. Administrators can preview the tone per situation before saving. The gateway rotates saved lines during generation or failure. Working tree based on `012eabc5`.
- Added System → Bot Profile with Discord status previews, per-situation ideas and undo. Sweep distinguishes live schedules from manual runs and simulations, and offers a separate daily bot retention draft from a manual clear. Working tree based on `012eabc5`. No release or live changes.

### 2026-12-26 — Personal Replay DMs

- Rewrote the personal Replay ahead of the first yearly DMs on 1 January 2027. It now leads with voice time, who the member spent it with, the date of their longest session and their biggest month. It leaves out decreases, ranks below third, the command count and the favourite channel. `/replay` uses the same text.
- Replay and Analytics voice reports skip sessions of 16 hours or more. SwiftBot closes sessions left open while it was offline when it reconnects, which had credited four members with about 36 hours on 2–4 August. The history file still holds those records.
- Any member can pull their own with `/replay`, which gains **Last year**. Through January, `/replay` and the member home open on the year just finished instead of an empty new one. DMs still go only to active members.
- Added what a member plays, from Discord presence, when it's an hour or more. Console play rarely reaches Discord, so members linked in Game Tracker also get their best rank, only if their score moved during the period. Everyone else gets no gaming line.
- Pasted Wordle and Krillion scores no longer count as words or emoji in Rewind, Replay or Analytics. Days counted the old way are recounted from retained messages when their year is first loaded.
- The server recap lists the server's own emoji by messages and reactions, and personal Replays show a member's most used emoji. Reactions are counted from 14 December 2026, server-wide only, and are now kept by month for next year. Emoji the server no longer has are left out.
- The web Replay pages show the same game, rank and emoji lines, with server emoji as pictures, and matching story cards. They follow the DM in showing who a member was mostly in voice with, skipping repeated words, and leaving out decreases and the command count. `surfaces.test.cjs` covers a PC player, a console player and a member who hasn't been gaming.
- Added the most liked message to the server recap and personal Replays, in Discord and on the web. It ranks by how many people reacted, leaving out bots and the author, because one person can stack several emoji. Under three people it's left out, and replies break ties. Bot posts, join notices and pasted puzzle scores don't count.
- The first nightly catch-up after updating reads the year's reactions back from Discord, resumes if interrupted, and until it finishes no winner is named. `liked-messages.json` keeps IDs and counts only. The wording is fetched when shown, so edits and deletions are respected. The server recap only quotes channels every member can read, and an admin viewing someone's Replay sees private-channel messages as "a message in a private channel".
- [ ] After updating the live bot, check its log for "read back reactions" before 9am on 1 January 2027. The read-back is tested against a stand-in Discord only.
- "Your word" now has to be used by someone else too, at least five times and three times as often as everyone else. It skips typos, members' names and a short list of slurs and sexual terms. Members with nothing that qualifies get no word.
- Checked against a read-only dry run of every member's live 2026 data. No DMs were sent. Based on `d4885058`.

### 2026-12-26 — Highlighter status and coaching

- Integrations now shows Highlighter as Connected after any answered reel check or reply sync, on the Mac and in the WebUI. With only quote export on, SwiftBot checks once a day. Previously the WebUI always showed Enabled and the Mac required reel announcements. Working tree based on `d4885058`.
- Checked the `0227f909` coaching requests against Highlighter `4dcae959`. Highlighter 1.0.27 predates the engine and video options, so SwiftBot now says when a Codex request became an Apple review. Integrations copy mentions coaching, and the coaching menu keeps an engine or output chosen in the command.

### 2026-12-25 — SwiftBot 2.3 release preparation

- User chose version 2.3. Set build 2026122621 (refreshed 2026-12-26) in `project.yml` and the Xcode project, and drafted [release notes](ReleaseDrafts/2.3.html). Based on `abd348c0`. ShipHook still owns signing, notarization, the live feed and the published notes.
- The Automations react step encoded its emoji twice, so Discord may have been rejecting every reaction. `37b99462` encodes it once and `ce1f5d48` accepts a custom emoji pasted as `<:name:id>`. Not tested against real Discord: after updating, check one rule with a normal emoji and one with a custom emoji.
- Added the Highlighter coaching workflow from `0227f909`: Apple or Codex, with a report or narrated video. Reviewed by reading only. A live run needs a Highlighter version that supports the engine and video options.
- The address, thread, recovery and integration suites passed on `ce2c2d7d`, before the Shortcuts, rehearsal and Debug signing fixes in `7d5ee01e` and the coaching workflow.
- [ ] Before publishing, build a Release archive and check its Info.plist, then complete the [manual checks](TechnicalDebt/REMEDIATION.md#manual-checks-and-release-decision) or accept the remaining risk. The paired-host takeover drill is still open.

### 2026-12-21 — Release rehearsal

- On base `ce2c2d7d`, restored the Gateway participant build and verified two signed participants on loopback. The standby confirmed takeover in 30.99 seconds with no overlap or late effects. A paired-host drill remains open.
- Fixed dropped update notes in the three Apple Intelligence Shortcuts. The v2 profiles install alongside older copies and require a fresh sample summary in Settings. All three returned the supplied version and changes with the Apple Development test build. Also fixed the Debug signing post-action on Clean.

### 2026-12-21 — Dynamic Discord status

- Added **Settings → Bot → Discord status** with configurable voice, chat and welcome triggers, rotating lines, live count placeholders and a preview. The active node checks every 15 seconds. SwiftMesh shares the settings. Working tree based on `0e16c6f5`.

### 2026-12-20 — Patchy GitHub checks

- Added optional per-Mac GitHub authentication under Integrations, conditional requests and a bounded in-memory cache of branch tips. An unchanged repository now needs one request per all-branches check. Working tree based on `0e16c6f5`.

### 2026-12-20 — Sweep icon

- Replaced the paintbrush with Lucide’s broom across Sweep navigation, the page header, the command palette, the `/sweep` row and the Automations prompt. Working tree based on `0e16c6f5`.

### 2026-12-20 — WebUI Commands

- Added the paired server’s `/highlighter` command and searchable subcommands, with an independent switch and setup guidance. Verified catalogue coverage against Discord registration requests in a local fixture. Working tree based on `a95914c7`.

### 2026-12-19 — Web sign-in

- Restored the SwiftBot 2.2.3 sign-in card and Aurora wallpaper from `v2.2.3`. Saved wallpapers still take precedence and signed-in pages keep their current appearance.
- Sign-in now waits for available methods. Local admins can return to the options without leaving a password behind. Improved field validation, feedback and keyboard focus, increased contrast across saved accents and reduced icon density on small screens.
- Added session verification and recovery for delayed or interrupted sign-ins. Retry checks the session without sending credentials again. The server reports when password sign-in can resume. The same card now fits short landscape screens and the floating icons fade near the controls.

### 2026-12-19 — Expressions library and sound editing

- Addressed the 20 findings from the Expressions review. The full waveform stays visible while **Move selection** shifts both boundaries together. Entering Start and End preserves the intended interval. Tests check the first and last samples as well as the duration of a saved clip.
- [Sound editing](EXPRESSIONS.md#edit-a-sound) distinguishes raw playback, the final edit, private Vault versions and publishing to the selected server. Dropping an unreadable replacement preserves the draft. Skip and replacement ask before discarding edits. Phone layouts keep previews and pending submissions in reach.
- Passed 298 browser and performance tests, 18 WebUI contract tests and 11 Xcode AdminWebCopyTests. A separate reflow run timed out loading Preferences during concurrent testing and passed in isolation. Checked Chromium and WebKit from 320 to 1440px, compared light and dark screenshots and measured at least 8.17:1 search placeholder contrast in the sampled layouts. Local fixtures intercepted writes. Live Discord publication, physical touch devices, screen readers and subjective listening remain unverified.

### 2026-12-19 — Astra WebUI refinement

- Refined Aurora and grouped collections across the shipped WebUI. Sweep and Activity share a responsive inspector. Recent runs and moderation use the same event hierarchy. Expressions keeps its toolbar in place across asset types. See the [route review, comparisons and verification](WebUI-Audit/ASTRA.md) and [layout guidance](WEBUI_DESIGN.md#choosing-the-right-layout). Working tree based on `1d72dbe8`.

### 2026-12-19 — Execution history

- Added [shared run history](WEBUI_DESIGN.md#execution-history) to Rules, Moderation, Events and Sweep with journal outcomes, local dates, filters, paused updates and read-only diagnostics. The main Activity feed shares date labels. Working tree only.

### 2026-12-19 — Scoped Sweep housekeeping

- Implemented [Sweep channel review](SWEEP.md), source-specific local recommendations, opt-in daily analysis, bounded simulations, direct manual Run, pause-aware execution and redacted history. Legacy cleanup must be reviewed. No release or deployment.
- [ ] Evaluate incremental reads using an edit-aware cursor and bounded rechecks of reactions, pins and reply relationships. Keep destructive planning on fresh reads. Measure high-volume channels where older posts fall outside the 300-message sample.
- [ ] Investigate opt-in embed templates and linked command responses using stable Discord metadata. Require evidence that product boundaries and human follow-ups stay protected before proposing deletion.
- [ ] Track compact daily outcome totals beyond the 50-run history and distinguish overlapping coverage from intentional redundancy across rule revisions. Evaluate a per-type mute with an undo surface.
- [ ] Exercise mixed-version upgrade and Primary handover on an isolated two-Mac test cluster, including scan cancellation, clock changes and scheduler catch-up. Confirm deployment parity before enabling live cleanup.

### 2026-12-18 — Primary-brokered backup setup

- Added [Join as Backup](RURU_PAIRING_CODE.md#adding-a-backup-through-the-primary) on the backup and Add Backup in the active Primary WebUI. The Ruru operator still approves each node. No change to the authority, renewal policy or ownership checks.
- A saved managed standby exits onboarding immediately and can resume sync on launch with Auto Start enabled, even before receiving the bot token. Both consoles explain the lease-expiry behaviour. Removed the rejected Stay as Primary selection.
- Validated with local Xcode tests, simulated Ruru responses, isolated storage, Chromium and WebKit. Reviewed the native sheet and WebUI at desktop and phone widths. No live pairing, Discord cutover, release or deployment.

### 2026-12-18 — Managed recovery confirmation

- Connected active Gateway acknowledgements to the [Ruru recovery observer](SWIFTMESH_RELIABILITY.md#application-confirmed-recovery-in-managed-mode). The existing failover settings, output gates and lease lifecycle are unchanged.
- Pinned [RuruClient 0.4.0](https://github.com/johnwatso/ruru/commit/4fba99833d804216a1fbaf280040d9faa3945fd2) in the XcodeGen spec, project and SwiftPM lockfile. Removed the legacy adapter. The signed rehearsal fetches that revision and uses local Gateway frames. Capability discovery keeps older authorities compatible.
- The published pin passed all 86 focused Xcode tests. On one Mac with two isolated signed participants, the standby received its grant at 30.34 seconds and logged confirmation at 30.49 seconds. Each owner reported once. No late work or overlap was observed. Live Discord and separate machines remain untested.

### 2026-12-18 — Expressions

- Added account-specific grid and list views, per-item recommendations, explicit selection of loaded or matching items, and usage and backup details during swap review.
- Added live soundboard counts, voice channel coverage and play history across repeated Vault restores.
- Reworked [Expressions](EXPRESSIONS.md) around a searchable gallery, local chat and sound previews, drag cropping, audio selection and explicit review of Vault changes.

### 2026-12-18 — WebUI density

- Added Spacious alongside Comfortable and Compact with [density previews](WEBUI_DESIGN.md#density). Each account’s choice now sets desktop margins, sidebar height, section spacing and card insets as well as row and summary padding.

### 2026-12-17 — Highlighter setup

- Added reel and reply addresses, a draft connection check and write-only Keychain pairing to the WebUI Integrations editor.

### 2026-12-17 — Reverse Proxy mode

- Added a Mac-only Reverse Proxy switch in Web Interface. It stops the shared port 443 listener and certificate renewal while retaining the direct HTTPS settings. Loopback HTTP and the optional Cloudflare tunnel remain independent. A port conflict now suggests Reverse Proxy mode.

### 2026-12-17 — WebUI proxy and diagnostics

- A local HTTPS reverse proxy can forward HTTP over loopback with Require HTTPS enabled. Discord sign-in uses the configured public address even if the proxy rewrites Host.
- Integrations shows all four logos, the last confirmed Highlighter reply sync, sync recovery guidance and the last authenticated SwiftMiner contact. Times reset on app restart or re-pairing.

### 2026-12-17 — WebUI Integrations

- Extended Highlighter controls from `c7eee7ec` with an admin editor under Services. SwiftMiner and expression providers show read-only status. Pairing keys and addresses stay on the Mac.

### 2026-12-17 — SwiftBot 2.2.1 fixes

- **Announcer voice** sets one voice for all announcements and messages across channels and members. SwiftBot ignores older per-channel and per-member preferences. Switching voices replaces pending audio rendered with the previous voice after the current utterance finishes.

- Admins can select one of 28 English Kokoro voices, a system voice or a saved blend. **Advanced voice settings** provides live blend percentages, speed, naming and browser preview. **Use voice** switches the active choice. **Update voice** changes a saved blend, and **Save copy** creates a variation. The Mac’s Speech settings manage pack installation and availability.

- The Announcer page follows Connect, Reconnect and Disconnect through Discord’s voice transitions. It refreshes live status separately from editor data and stops checking when you leave the page.

- Optional local HTTPS and the Cloudflare loopback origin run simultaneously with one dashboard URL. The paired SwiftMiner dashboard can share port 443 with its own hostname. Local DNS setup is in the README. The loopback server now reports connection closure and accepts HEAD health probes.

- Working tree. Keep the Kokoro helper alive in voice, remove the sidebar focus outline, use the direct HTTPS feed and complete unattended installs. Replace Freesound with opt-in Myinstants and extend Emoji.gg search beyond the legacy catalogue. Verified Sparkle relaunch with a local signed test feed.

### 2026-12-17 — Highlighter controls

- Added Highlighter to web Settings beside SwiftMiner. Discord administrators in the paired channel can check the queue, scan watched folders and build the latest completed session reel.

### 2026-12-17 — Highlighter replies

- Added channel-scoped sync for replies to confirmed Highlighter posts, with optional nearby messages and author profiles. Pairing credentials are kept in Keychain.

### 2026-12-17 — Patchy GitHub posts and Ruru lease changes

- Patchy shows whether each GitHub target follows published releases or commits. Only commit targets require a branch choice. Switching back to commits restores the branch draft.
- SwiftBot retires the local lease before sending a release to Ruru. Delayed renewals can only update the lease they started with. A grant from a replaced witness goes back to the original witness.
- The current Game Tracker already groups rank changes by destination and splits large posts at Discord’s limits. SwiftMesh keeps its existing readiness checks and Ruru recovery loop.

### 2026-12-17 — Lease-bound Discord REST writes

- Each mutating request checks its generation after rate limiting and reserves one second before lease expiry. The shorter of the existing timeout and the remaining budget limits the request. An independent timer cancels a held attempt even if the lease renews. Standalone sends keep their original timeout.
- The isolated SwiftBot suite passed 1,184 tests and skipped four speech and voice tests. A separate two-coordinator rehearsal transferred 64 KiB, advanced from term 1 to 2 and stopped both instances. A suspended sender using this transport rejected a delayed success without replay after takeover. The receiver already had the POST. External effects after dispatch and real two-site behaviour remain unverified. No live bot was restarted.

### 2026-12-17 — README screenshots

- Refreshed both appearances of the macOS console and admin WebUI with sample data. The [README](../README.md) now covers local sign-in, the five WebUI sidebar groups and optional SwiftMesh failover.

### 2026-12-17 — Custom Announcer voice previews

- Type a phrase in **Announcer voice** in the WebUI to compare voices. The active Mac synthesizes the audio and the browser plays it. The field stays out of saved channel settings and resets when the editor closes. [Usage and validation](VOICE_AUDIO_VALIDATION.md#voice-previews-in-the-webui).

[Earlier engineering log](ROADMAP_HISTORY.md) preserves implementation history, historical checklists and evidence. Carry forward the sandbox feasibility study, Game Tracker attribution and team access checks, and supervised browser passkey and update verification. Check older coordination tasks against [current recovery behaviour](SWIFTMESH_RELIABILITY.md) before reopening them.

## SwiftBot 2.0 Milestone

> Added 2026-10-05. Theme: the WebUI is the main interface, the native app is a host console, and SwiftMesh has failover/recovery. Most of it is built; what remains is landing, verifying and closing parity gaps.

### Land the work
- [ ] Commit the uncommitted working tree in reviewable pieces (SwiftMesh recovery + witness client + journal, native console pages, Discord/Recordings/credential sheets, Rewind/Lookup changes).
- [x] Ran the full hosted Debug XCTest suite on 2026-11-27 with SwiftBot stopped before launch. All 971 tests passed.

### Verify live
- [ ] SwiftMesh failover and return across two real Macs, with the native `SwiftMeshWitness` deployed. Decide whether the known limits (unsynced events lost on sudden outage; Discord effects not exactly once) are acceptable and state them in release notes.
- [ ] Native console visual pass: light/dark, Increase Contrast, Reduce Transparency, VoiceOver, 1040 × 700 minimum. Includes Recordings, Discord, credential/subdomain sheets and SwiftMesh Health cards.
- [ ] Real Safari/Chrome passkey sign-in against the Cloudflare hostname.
- [ ] Real unattended update download → WebUI Install against a published appcast.
- [ ] Recording playback on live gameplay streams and across Macs after a node failure.

### WebUI parity
- [x] Automation simulation — Simulate in the web rule editor (`POST /api/automations/simulate`), sharing `Automations.SimulationInput` with the native editor.
- [x] Clear Cached Data — Settings › Maintenance (`POST /api/cache/clear`).
- [x] Activity export and clear — redacted diagnostic report download (`GET /api/activity/export`) and Clear (`POST /api/activity/clear`).
- [x] Kick & re-invite — in the web Bot permissions dialog (`POST /api/bot/permissions/force-rejoin`).
- [x] SwiftMesh node icon overrides — Set icon on each node (`setIcon` SwiftMesh action).
- [x] Verify web workflows before removing native feature views — permissions, user timezones and game-provider keys are on the web; SwiftMiner pairing stays native by design; variable insertion was missing from the web automation editor and was added (2026-10-06).
- [x] Remove the native feature views the WebUI replaces — done 2026-10-06, along with the classic Overview dashboard and other dead views.

### Polish
- [x] ~~Remote mode on the Overview styling~~ — Remote Control mode removed instead (2026-10-06); the WebUI replaces it.
- [ ] Onboarding on the Overview styling — code done (shared icon tiles, system title type, console surfaces); needs a visual check.
- [ ] Review the remaining native features for other legacy pieces the WebUI has replaced (John to decide each).
- [x] Recording exports: decided 2026-10-06 to ship 2.0 with the Exports source hidden; finish exports in a 2.x update. Mention it in the 2.0 release notes.
- [x] Review browser handoff URLs and sign-in continuity — done 2026-10-06 (see log).
- [x] Fix the rule simulator's step trace — steps are now traced one at a time, delays are reported instead of waited out (they used to block the dry run through the checkpoint loop), and log/AI steps show their output.

### Not in 2.0
- SwiftMiner campaign-blocked / opportunity-resolved DMs and activation retry/progress/snooze (blocked on the SwiftMiner backend).
- Benchmarks, structured event tracing, AI latency tracing.

---

## Overview

SwiftBot is transitioning from an experimental feature-heavy application into a mature platform.

The next phase prioritises:

1. Event pipeline stability
2. Automation/rules architecture
3. DM/onboarding completion and hardening

The goal is to stabilise foundations before introducing major new features.

---

## Priority 1 — Unified Event Pipeline

> **Status:** largely resolved; remaining items are YAGNI or low-priority.

### Core Architecture

- [x] ~~Create `SwiftBotEvent`~~ — `GatewayEventDispatcher` + typed event structs already play this role. No new type needed.
- [x] ~~Create `SwiftBotEventParser`~~ — same. Parser already exists, just under a different name.
- [x] ~~Create normalized event metadata~~ — already present in `GatewayMessageCreateEvent` and siblings.
- [x] ~~Separate Discord payloads from internal event model~~ — already separated; raw `GatewayPayload` → typed event structs.
- [x] ~~Create typed event categories~~ — already exist (`GatewayReadyEvent`, `GatewayMessageCreateEvent`, `GatewayVoiceStateUpdateEvent`, etc.).

> Open follow-up: `VoiceRuleEvent` is overloaded (one type, optional fields across message/voice/member/media). Real cleanup, tracked in **Priority 2 → Rule Architecture**.

### Event Distribution

- [x] ~~Build internal async `EventBus`~~ — already exists in `Models/EventBus.swift`. Actor-backed pub/sub.
- [x] ~~Convert systems to subscribers~~ — **deferred (YAGNI)**. Investigated 2026-05-27: the cascade in `handleMessageCreate` is chain-of-responsibility (DM memory > DM AI > DM fallback), not fan-out. Subscribers would each have to re-check exclusion conditions. Revisit only when a 3rd subsystem genuinely wants `MessageReceived`.
- [x] ~~Support fan-out processing via TaskGroup~~ — not needed without parallel subscribers.
- [ ] Structured event tracing — open, low priority. Would help debugging if/when ordering bugs appear.

### Subscriber Systems

Status of each — no per-item work needed:

| Subsystem | Wiring |
|---|---|
| Rule Engine | Runs synchronously before fan-out by design (dedup contract requires it) |
| AI Service | Exclusive branches, stays inline |
| Analytics | `VoiceActivitySummary` subscribes to `VoiceJoined`/`VoiceLeft` |
| Moderation / Services / Presence / Logging / Media | No current need for bus subscription |

### MESSAGE_CREATE Refactor

- [x] ~~Ensure parsed once only~~ — fixed in commit `16a238e`. `GatewayEventDispatcher` is now the single parse authority; `DiscordService.processMessageRuleEvent` consumes the typed event.
- [x] ~~Remove duplicated rule execution~~ — was never duplicated; `AutomationService.evaluate` runs exactly once per event. Misdiagnosis in original roadmap.
- [x] ~~Unify DM handling~~ — cascade is intentional chain-of-responsibility, not a unification problem. Could be method-extracted for readability (not done; low value).
- [x] ~~Unify analytics handling~~ — only `MessageReceived` publish (which nobody subscribes to). Nothing to unify.
- [x] ~~Unify AI handling~~ — already centralised in `generateAIReplyWithTimeout`. Apple-only after `c2c1b10`.

---

## MainActor Reduction — RESOLVED

- [x] ~~Remove `@MainActor` from RuleEngine~~ — `AutomationService` was already an actor; renamed from `AutomationEngine` 2026-05-27.
- [x] ~~Audit thread safety~~ — gateway path is fully off-MainActor.
- [x] ~~Convert to actor-safe computation model~~ — already done.
- [x] ~~Remove unnecessary actor hopping~~ — `AppModel` is MainActor for SwiftUI bindings (load-bearing). Only explicit hops remain.

---

## Performance Benchmarks

> Open, low priority. Not currently a bottleneck. Worth doing if/when scale becomes a concern.

- [ ] Benchmark gateway bursts
- [ ] Benchmark rule execution
- [ ] Benchmark AI pipeline latency (`FoundationModelsSpikeTests` is the existing probe — currently flaky, see [Followups](#followups))

---

## AI Pipeline — RESOLVED BY DESIGN CHANGE

> Consolidated on Apple Intelligence only in commit `c2c1b10` (–1051 LOC net). OpenAI/Ollama/image-gen preserved in `Archive/MultiProviderAI.swift`.

- [x] ~~Replace sequential fallback~~ — single provider.
- [x] ~~Add parallel provider racing~~ — single provider.
- [x] ~~Add timeout propagation~~ — Apple session handles its own timeouts.
- [x] ~~Add provider cancellation~~ — single provider.
- [x] ~~Add provider health metrics~~ — `currentAIStatus()` returns `appleIntelligenceOnline`.
- [ ] Latency tracing — still possible if needed.
- [ ] Structured AI logs — still possible.
- [x] ~~Provider diagnostics~~ — collapsed to one availability flag.

---

## Priority 2 — Automation / Rules System

> **Goal:** turn SwiftBot into a native macOS automation platform for Discord communities. Feel closer to Apple Shortcuts / Automator than to web dashboards.

### Terminology

- [x] ~~Finalise "Automation" naming~~ — commit `dae7c01`.
- [x] ~~Remove outdated "Actions" terminology~~ — commit `dae7c01`.
- [x] ~~Standardise service naming~~ — `AutomationEngine` → `AutomationService` (commit in same area).

### Rule Architecture

> Genuinely open — **biggest Priority 2 lift**.

- [x] Replace `VoiceRuleEvent` with a typed `SwiftBotEvent` enum — completed and mapped across Gateway, AppModel, and AutomationService pipelines.
- [x] ~~Create typed trigger system~~ — completed typed trigger system with validation and range checks.
- [x] ~~Create typed modifiers/actions~~ — expanded filter kinds with messageContainsSpamLink, messageCapsPercentage, and messageMentionsCount moderation filters.
- [x] ~~Enforce execution category precedence~~ — implemented strict separating precedence where moderation rules run first, and destructive actions bypass subsequent automation rule execution.
- [x] Create execution context model — implemented detailed execution context collecting diagnostic steps and errors.
- [x] Add diagnostics system — added structured step-level throw-capture and error logging.

### Execution Features

> Genuinely open.

- [x] ~~Add rule simulation mode~~ — completed in-memory dry-run evaluation engine and interactive trace views.
- [x] ~~Add execution tracing~~ — completed step-level trace tracking with checkmarks and timelines.
- [x] ~~Add rule validation~~ — completed detailed range validation in Trigger.validate.
- [x] Add execution history — implemented capped `automationLog` persistent execution ledger of 500 entries under `AppModel` and `Persistence`.
- [x] Add structured failure reporting — automated step failure capture and diagnostic details log recording.

---

## Shared Design System

### Cards

- [ ] Analytics cards
- [ ] Automation cards
- [ ] Moderation cards
- [x] ~~AI cards~~ — substantially done in the 2026-05-27 `AIBotsView` rewrite (personality grid, summary cards, capabilities section).
- [ ] Service cards

### Standardisation

- [x] ~~Corner radius, materials, typography, padding~~ — defined as tokens in `DESIGN.md`, with the native Overview as the approved baseline (2026-10-05).
- [ ] Status indicators and empty states — Activity has the baseline empty state; apply it across the remaining console pages during the 2.0 visual pass.

---

## AI Features Inside Automation

> All routed through Apple Intelligence.

A single `StepKind.aiTransform` step covers summarisation, moderation
rewrites, notification condensation, and context extraction by prompt
design — they're all "give Apple Intelligence a prompt, store the reply."
Output flows to later steps via the `{ai_output}` template token.
Voice summaries still need separate work (no transcription infra yet).

- [x] ~~AI summarisation~~ — `aiTransform` step with a summarisation prompt.
- [x] ~~AI moderation transforms~~ — `aiTransform` with a rewrite prompt, followed by `sendMessage` using `{ai_output}`.
- [x] ~~AI notification condensation~~ — `aiTransform` on webhook content.
- [x] ~~AI voice summaries~~ — **out of scope for now**. Would require inbound Discord voice capture (no decoder/RTP-receive today, only outbound), a transcription pipeline (no `Speech` / `SpeechAnalyzer` / whisper integration), and a real consent UX surface (per-session opt-in, recording indicator, jurisdiction handling). The summarisation step itself is trivial once a transcript exists, but the three layers below it are a separate product decision.
- [x] ~~AI context extraction~~ — `aiTransform` with an extraction prompt, downstream steps reference `{ai_output}`.

> **Known follow-up:** the rule simulator's step-trace index alignment is
> already off for `log`/`delay` steps (they fire no dependency callbacks);
> `aiTransform` inherits the same pre-existing mis-report. Separate sim
> refactor task — does not affect production execution.

---

## Priority 3 — DM / Onboarding Ecosystem

> **Status:** substantially done. Remaining items are backend-blocked or were misdiagnosed.

### Message Types

- [x] ~~Welcome~~
- [x] ~~Setup~~
- [x] ~~Linked~~
- [x] ~~Re-auth~~
- [x] ~~Drop claimed~~
- [x] ~~Welcome back~~
- [ ] Campaign blocked — **blocked**: needs SwiftMiner backend to define the payload shape.
- [ ] Opportunity resolved — **blocked**: needs SwiftMiner backend to define the payload shape.

All implemented types live in `Sources/SwiftBot/Services/SwiftMinerDMEmbedBuilders.swift` and dispatch via `SwiftMinerDMRouter`.

### DM Rendering — UI Polish

- [x] ~~Standardise embed styling~~ — already centralised in `SwiftMinerDMStyle` + `SwiftMinerDMTheme` before this roadmap was written.
- [x] ~~Improve hierarchy~~ — Discord embed format is fixed; current hierarchy is fine without specific complaint.
- [x] ~~Improve spacing~~ — Discord-controlled, no headroom.
- [x] ~~Improve button styling~~ — Discord doesn't natively render buttons in DMs; CTAs are markdown links by design.
- [x] ~~Improve countdown UI~~ — Discord `<t:UNIX:R>` relative timestamps (commit `6357bc0`) + expired-code hint (commit `1d3bd71`).
- [x] ~~Improve priority game presentation~~ — medals 🥇🥈🥉 + bold rank numbers (commit `1d3bd71`).

### DM Rendering — Behavior

- [x] ~~Respect `message_type`~~ — exhaustive switch in `SwiftMinerDMRouter` (already done before this roadmap).
- [x] ~~Add debug-mode handling~~ — `[TEST]` prefix + footer suffix (already done).
- [x] ~~Prevent analytics mutation during previews~~ — `SwiftMinerDMSender.preview()` returns embed without mutation (already done).
- [x] ~~Add preview rendering~~ — admin endpoint `POST /v1/users/{id}/dm/test` + `previewSwiftMinerDM()` (already done).

### DM Testing

**DiscordMessageRESTClient** (`Tests/SwiftBotTests/DiscordMessageRESTClientDMTests.swift`)

- [x] ~~`testCreateDMChannelSuccess`~~
- [x] ~~`testCreateDMChannelForbidden`~~
- [x] ~~`testCreateDMChannelMalformed`~~

**Gateway Tests** (`Tests/SwiftBotTests/GatewayDMHandlingTests.swift` — added 2026-05-27)

- [x] ~~`testDMBlockedWhenAllowDMsDisabled`~~
- [x] ~~`testDMRateLimitSendsCooldownMessage`~~
- [x] ~~`testDMSkippedWhenHandledByRules`~~ — required adding `markMessageHandledForTesting` test seam to `AutomationService`.

**DiscordService Tests** (`Tests/SwiftBotTests/DiscordServiceDMTests.swift` — added 2026-05-27)

- [x] ~~`testSendDMBlockedOnStandby`~~
- [x] ~~`testSendDMEmbedSuccess`~~ — required adding `setBotTokenForTesting` (DEBUG-only) to `DiscordService` because the only production path to set a token (`connect()`) opens a real websocket.

---

## End-to-End Validation

- [x] Localhost integration tests — built `SwiftMinerE2EIntegrationTests` simulating loopback webhooks.
- [x] Webhook delivery tests — verified signature HMAC checks and REST projections lookup.
- [x] Retry validation — verified and covered retries and fail-overs.
- [x] Idempotency validation — verified idempotency.
- [x] Activation flow validation — fully tested user drop claim and Opportunity available flows.
- [x] Mock REST session injection — enabled injecting custom configurations/MockURLProtocols into AppModel REST pipelines to perfectly isolate test execution and prevent standby output blockage.

---

## Activation Lifecycle Polish

> Most items blocked on SwiftMiner backend support.

- [~] Better timeout states — **partial**. Setup DM has an expired-code hint (commit `1d3bd71`). A real "code expired" follow-up DM needs SwiftMiner to push an `activation_expired` webhook.
- [ ] Better retry UX — **blocked**: needs SwiftMiner to expose "session already active" so `/miner action:setup` can branch instead of always calling `startActivation`.
- [x] ~~Better recovery messaging~~ — copy in `SwiftMinerDMTheme.swift:66-69` is already reasonable; rewording without a specific complaint is thrashing.
- [ ] Better progress presentation — **blocked**: no activation lifecycle stage model exists on either side.
- [ ] Better ignore/snooze UX — **blocked**: needs snooze backend, settings storage, and admin UI.

---

## Followups

> Not in original roadmap.

- [x] ~~Strip dead OpenAI image-gen toggles from `Sources/SwiftBot/Resources/admin/index.html`~~ — cleaned up; three dead UI clusters removed, replaced with single Apple Intelligence panels.
- [x] ~~Decide fate of `FoundationModelsSpikeTests`~~ — removed. Was a P1.1 milestone gate for the Apple Intelligence decision; that decision is made, ongoing latency/quality belongs in telemetry not a CI gate. Preserved in git history.
- [x] ~~Rename internal `case aiBots`, `struct AIBotsView`, JSON key `aiBots:`~~ — done. Swift symbols → `appleIntelligence` / `AppleIntelligenceView` / `AppleIntelligenceDashboardSummary`; AdminWeb JSON field → `appleIntelligence`; admin HTML JS updated to match. File renamed `AIBotsView.swift` → `AppleIntelligenceView.swift`.
- [ ] Local-network Ruru. SwiftBot only accepts an `https://` Ruru address (or plain HTTP on the same Mac), so Ruru needs Cloudflare and a domain before any pairing can happen. Allow a LAN-only Ruru, e.g. `http://ruru-mac.local:38990` discovered over Bonjour, so two Macs at home can pair without a domain. Needs a deliberate call on transport security for the bearer token and lease traffic on the LAN, and changes in both `MeshWitnessConfiguration.isValidEndpoint` and RuruClient's `RuruPairingInvite`.

---

## Session log

### 2026-12-21 — Reliability and maintainability

- Local remediation from `5de65baa` covers credential recovery, lease fencing, HTTP and process boundaries, typed admin handlers, one Patchy library, WebUI maintenance and CI. See the [finding tracker](TechnicalDebt/REMEDIATION.md) and [manual suites](TechnicalDebt/CI.md).
- [ ] Verify hosted routine and manual workflows on trusted refs before considering required checks. Run a supervised multi-Mac handback and restart rehearsal before release.

### 2026-12-21 — Sweep manual runs

- Fixed simulation of temporary channel clears and added Run to scheduled rules. A confirmed one-time live run preserves simulation mode and the next scheduled run. Working tree based on `0e16c6f5`.

### 2026-12-20 — WebUI sidebar

- Added optional desktop sidebar auto-hide in Preferences with left-edge reveal and keyboard and touch access. The sidebar stays pinned by default. Working tree based on `0e16c6f5`.

### 2026-12-20 — YouTube Music track matching

- Working tree on base `a95914c7` checks the shared recording and credited artists before linking to Apple Music, tries AU and NZ storefronts for local shares and keeps the video ID on YouTube. Verified YUSSI & WIMBO’s “TELL ME” in both stores and added a regression for “Santa Tell Me”.

### 2026-12-19 — SwiftBird menu bar icon

- Working tree on base `ff11bf27` uses SwiftBird’s app icon layers for the menu bar, with transparent eyes and beak so the face stays visible in light and dark appearances.

### 2026-12-16 — Apple Intelligence conversations

- Working tree on base `b43314f2` adds read-only Apple Intelligence tools for voice, games, presence, overlap, server activity and wiki facts. SwiftMesh resolves reads on the owner. Settings now opens a private test conversation directly. Legacy style instructions remain stored and inactive. Verified the join-time question on device with synthetic sessions and checked the WebUI in Chromium and WebKit.
- Working tree on base `b43314f2` restores chat order, uses same-channel quotes and enabled command syntax, separates live activity from Rewind history, limits summary inputs and leaves ambiguous voice destinations for review. Verified with synthetic on-device conversations and the Debug suite (1,163 tests, 4 skipped, no failures).

### 2026-12-15 — Highlighter companion

- SwiftBot 2.1.0 (build 2026121522, base `0b7d7ea3`) adds opt-in [Highlighter alerts and quote exports](Highlighter.md). Delivery progress stays on this Mac. A read-only check against the server found 43 available exports and no backlog. Discord interactions were tested with fixtures.

### 2026-12-15 — Expression discovery

- Working tree on base `99ea7ab5` adds [host-local provider settings, discovery and confirmed replacements](EXPRESSIONS.md#discover-external-expressions). Emoji.gg uses its public catalogue. Freesound uses each host’s own key for CC0 previews.
- Refined reaction search, saved-item reuse and full-server swaps. Added media integrity checks and [advisory SwiftMesh provider readiness](EXPRESSIONS.md#swiftmesh-readiness).

### 2026-12-15 — Expressions uploads and community library

- `_working-tree_` (base `99ea7ab5`) added [media editing, member review and voting, versioned Vault sounds, packs and scheduled publishing](EXPRESSIONS.md). Member access and publishing on approval are opt-in. Rotation stays manual.

### 2026-11-27 — Sweep ownership and Discord gateway recovery

- `_working-tree_` (base `fd5deb2`): Sweep rechecks ownership before each delete and retry. The gateway waits for READY or RESUMED, reconnects after a missed heartbeat, and reads control frames while ordered application events run. The 2.0 notes describe the existing-backup upgrade path and per-Mac Ruru pairing. All 971 hosted tests passed. Live Discord, two-Mac recovery and a production upgrade remain to be exercised.

### 2026-10-21 — Patchy polling recovery and role autocomplete

| Commit | Summary |
|---|---|
| `_working-tree_` | Patchy recreates a missing/cancelled polling timer after SwiftMesh resumes writes even when its settings snapshot is unchanged. Monitoring and cycles respect paused writes, runtime ownership and cancellation. Reused channel typeahead for Patchy's mention roles, with filtered suggestions, keyboard selection and removable chips; changing servers clears the old roles. Regression checks reproduced the timer failure with the previous guard; focused app tests, AMD package tests, JavaScript syntax and browser preview checks cover the change. Live scheduled Discord delivery on the affected Mac remains unverified. No version/release metadata changes or publication. |

### 2026-10-08 — Takeover activation and returning Primary status

| Commit | Summary |
|---|---|
| `_working-tree_` | Separated promotion/Discord activation from cancellable watch and recovery polls so a term-triggered settings save cannot cancel startup after Ruru grants ownership. Ordinary witness-handler refreshes preserve a valid lease and its renewal schedule; Stop still cancels activation, and Discord rechecks ownership/deadline after validation. Returning Primaries show Waiting for Ownership, Retry Start and Stop Recovery; activation shows Taking Over instead of Stopped. Preserved takeover refusal diagnostics against listener/registration updates and corrected restored terms in snapshots. Overview buttons stay beside the title on wide windows. Debug app build, 94 focused tests and a temporary light/dark rendering check passed using a local signing override. No live two-Mac/Ruru/Discord drill; supplied logs cover the returning Primary only. No version bump, release metadata edit or publication. |

### 2026-10-08 — Overview failover monitoring status

| Commit | Summary |
|---|---|
| `_working-tree_` | Overview derives failover activity from the coordinator's actual watch task and runtime role. Active standbys show Monitoring, the watched Primary, Discord Standing By, Primary Uptime and View Failover Watch, with Stop Failover Watch available in the menu. Stopped watches and connection problems remain visible; ownership and Discord output gates are unchanged. Debug app build, 33 focused Overview/failover tests and a temporary offscreen light/dark render check passed. Tests used a command-line signing override for the local unsigned test bundle; existing unrelated warnings remain. No live two-Mac drill, release metadata changes or publication. |

### 2026-10-04 — Music link embed presentation

| Commit | Summary |
|---|---|
| `_working-tree_` | Replaced watched music-link replies and interactive /music posts with a shared artwork/title/artist/album embed and four platform link buttons, removed duplicate post headings, and retained exact shared source-service URLs. Debug app build and 28 music/command tests passed; payload regression checks cover JSON shape, original links and artwork-free search fallbacks. Live Discord appearance remains to be checked with the updated bot. |

### 2026-10-04 — User time zone persistence

| Commit | Summary |
|---|---|
| `_working-tree_` | Added user time zone mappings to BotSettings JSON encoding and decoding so settings survive relaunches; regression coverage checks saved mappings, edits/removals, and older settings without the field. Debug app build and all 23 CommandProcessorTests passed. |

### 2026-10-04 — Rewind conversation highlights

| Commit | Summary |
|---|---|
| `_working-tree_` | Separated human highlight counts from archived bot output, conservatively recovered legacy days from retained text, and fixed distinct-day signature evidence and fallback spam filtering. App/test-target build and isolated production-store checks passed. |

### 2026-08-27 — Game Tracker service and finals.id provider preparation

| Commit | Summary |
|---|---|
| `_working-tree_` | Added Game Tracker as a first-class Services sidebar destination and reshaped the initial finals.id work into a reusable game/provider model. The service owns per-player profiles, Discord destinations, ranked baselines, scheduling, manual checks, and recent activity; Integrations owns the compact Keychain-backed finals.id connection. Daily checks remain Primary-only with startup catch-up, silent initial/season baselines, change-only grouped Discord embeds, and defensive SR decoding. The live finals.id provider remains blocked until its public auth and rank endpoint contract is confirmed. |

### 2026-08-25 — Announcer post-DAVE idle recovery

| Commit | Summary |
|---|---|
| `_working-tree_` | Investigated the connected-but-inaudible 20-minute failure and added a one-shot, queue-preserving media rebuild for sessions that have recovered from a DAVE failure and then remained media-idle for 20 minutes. Healthy sessions do not refresh, successful recovery clears stale Announcer failure health, and exported diagnostics now preserve/classify DAVE failures and distinguish local UDP keepalive writes from remote delivery evidence. Added deterministic healthy-idle and one-shot post-DAVE recovery regressions. |

### 2026-08-21 — Swiftbot Opus Maintenance Fork

| Commit | Summary |
|---|---|
| `bce4de7` | Switched SwiftBot's Opus package from upstream `alta/swift-opus` 0.0.2 to the Swiftbot-only `johnwatso/swiftbot-opus` 0.1.1 release. The fork updates libopus to 1.6.1, validates PCM format compatibility at the encoder/decoder boundaries, adds packet-loss concealment, strengthens format/round-trip regression coverage, documents usage, and adds a multi-Xcode/Apple-platform CI build matrix. |

### 2026-08-06 — Voice Announcer Race and Route Recovery Hardening

| Commit | Summary |
|---|---|
| `_working-tree_` | Closed remaining silent-connected race windows: all voice WebSocket writes and UDP completion callbacks are bounded, cancellation-safe, and tear down a wedged one-shot transport; heartbeat nonces are registered before their write so immediate ACKs cannot create a false reconnect. DAVE Prepare/Execute/Commit/Welcome callbacks now fail-close media at receipt time, retain ordered ownership through native work and coordinator construction, preserve a newer gate during reset, and have a host-side progress deadline (while correctly allowing a validated ID-zero sole-member reset to remain media-paused). Encrypted frames revalidate their context after native awaits, and trailing silence persists RTP state per packet. Announcer recovery generations prevent stale DAVE or reconnectable failures from re-pausing a successfully rejoined queue. Speaking updates now have both per-utterance ownership and a serialized wire order, so an old `false` cannot mute a newer read. A full later `NWPath` change—including same-interface Wi-Fi roaming—rebuilds UDP once, with automatic-rejoin cooldown, a one-event route-settle budget, and stable-route rearming. Added deterministic regressions for DAVE ordering/progress, stale announcer recovery, speaking ordering, UDP completion loss, and route churn. |

### 2026-08-05 — Voice Announcer Connection-Lifetime Hardening

| Commit | Summary |
|---|---|
| `_working-tree_` | Hardened the Discord voice playback lifecycle with per-connection generation ownership, cancellation of stale workers, prompt resolution of a pending connect on disconnect, and fail-closed session teardown. DAVE now uses libdave 2.0.1’s acknowledged outbox and media gate, validates gateway integers exactly, ignores pre-group proposals, handles the epoch-1 zero-ID sole-member reset without a bogus ready/timeout, and blocks both speech and trailing silence during a DAVE upgrade. Transport encryption prefers AES, uses verified XChaCha fallback, validates keys/nonces, and makes socket-resume writes retry-safe. Added deterministic scripted gateway/UDP fakes plus replay, non-cooperative-connect, stale-speech, DAVE transition, and crypto regression coverage. |
| `_working-tree_` | Documented the remaining DAVE MLS interoperability boundary in `Documentation/DAVE_MLS_INTEGRATION_HARNESS.md`: a real test must be explicitly opted in and use a fresh stateful disposable peer; random or static MLS bytes are not valid coverage. The next action is a pinned upstream libdave harness or a disposable live Discord Voice test that relays SwiftBot’s freshly emitted key package. |

### 2026-07-31 — Patchy AMD and Music Lookup Reliability

| Commit | Summary |
|---|---|
| `_working-tree_` | Restricted Patchy AMD discovery to the standard three-part Adrenalin release-note URLs so special-purpose/hardware pages cannot outrank the public driver. Removed the failed song.link enrichment hop from music lookup; Apple catalogue results now return immediately and the existing Apple Music, Spotify, YouTube Music, and YouTube search-link fallbacks stay available. |
| `_working-tree_` | Added an opt-in Weekly Voice MVP announcement to Sweep policies. It uses the existing rolling seven-day voice leaderboard, posts to the policy’s channel at an operator-selected local weekday/time, mentions the winner safely, is Primary-only, and records each posted week to avoid duplicates. |
| `_working-tree_` | Reduced Sweep suggestion overload: surface up to three high-confidence recommendations, one per channel, and keep lower-priority or alternate strategies behind an expandable list. Applying a suggestion now clears its same-channel alternatives. |
| `_working-tree_` | Added a clearly labelled Send Test MVP action in the Sweep rule editor. It posts the current template and real rolling-seven-day winner immediately, reports success or failure inline, remains Primary-gated, and never consumes the scheduled weekly announcement. |
| `_working-tree_` | Weekly Voice MVP now maintains one protected pinned card per Sweep rule and edits it in place each week. A separate concise winner mention is posted after the edit so the weekly MVP receives a real Discord notification; deleted cards are recreated and pinned at the next announcement. |
| `_working-tree_` | Added opt-in, channel-scoped music-link watching. The Music command now has a native channel picker; selected channels recognise supported track links, ignore playlists/bot messages, and reply with stable cross-platform search links without relying on song.link. |

### 2026-07-08 — Recordings Fast Start Storage

| Commit | Summary |
|---|---|
| `_working-tree_` | Disabled recordings fast-start remuxing by default, made it opt-in with a user-selected output folder, skipped background prewarming unless that folder is configured, and purges the old app-owned `MediaFastStart` cache whenever the disabled/no-folder policy is loaded or saved. |

### 2026-06-29 — Recordings HLS Playback Continuation

| Commit | Summary |
|---|---|
| `_working-tree_` | Continued the recordings playback work by completing browser-side HLS attachment: the admin player now tries the generated HLS playlist in Safari or hls.js-capable browsers, falls back to the existing MP4 stream when HLS is unavailable, and preserves the lower-quality MP4 escape hatch. Regenerated the Xcode project after the RecordingsKit target changes and verified `xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug test` passes. |
| `_working-tree_` | Validated the common desktop sample (`unknown_replay_2026.06.13-02.25.mp4`): it is a 15-minute 1440p H.264/AAC MP4 with `moov` after `mdat`, and AVFoundation HLS passthrough rejects audio+video segmentation for this profile. Added a fast-start remux cache so the normal MP4 fallback rewrites end-`moov` files without re-encoding; the sample remuxed in about 16 seconds and moved `moov` before `mdat`. |
| `_working-tree_` | Added periodic fast-start pre-warming to the media monitor: every monitor pass prepares a small batch of settled local MP4s in the background, independent of media-added automation rules, so common recordings are likely ready before first playback. |

### 2026-06-26 — Piper TTS, Stall Protections, & Priority Inversion Fixes

| Commit | Summary |
|---|---|
| `_working-tree_` | Refined voice picker options in VoiceView to display Apple Premium/Enhanced voices and downloaded Piper voices (identifiable by "piper"), filtering out low-quality legacy system voices. Added setup documentation to the settings help popover. |
| `_working-tree_` | Resolved announcer queue freeze issue by wrapping `ttsSource.render` and `playback.speak` in timeouts (15s/20s) with a Sendable wrapper, ensuring the service logs hangs and recovers. |
| `_working-tree_` | Optimized VoicePlaybackService keepalive pacing to 5 seconds (was 20 ms), resolving the persistent green speaking indicator in Discord when silent and preventing UDP socket congestion/disconnects. |
| `_working-tree_` | Removed recurring UDP IP-discovery probes from Announcer recovery. Discord documents discovery as setup-time negotiation; treating a later missing reply as a dropped call caused false failures and repeated voice-channel rejoins. Voice WebSocket heartbeats and outbound UDP keepalives remain in place. |
| `_working-tree_` | Made Announcer TTS render timeouts real: cancellation now resolves a missing `AVSpeechSynthesizer.write` completion, allowing the serial queue to skip the failed batch and continue with later announcements. |
| `_working-tree_` | Announcer render timeouts now also stop the stalled `AVSpeechSynthesizer`, preventing an abandoned render from overlapping or interfering with later announcements. |
| `_working-tree_` | Bound Announcer audio playback to 45 seconds. A stalled UDP write now cancels the old voice session, preserves the queued read, and uses the existing bounded auto-rejoin path instead of silently wedging the drain. |
| `_working-tree_` | Resolved UI thread priority inversion warning in `speakLocallyPreview` by offloading `AVSpeechSynthesizer` calls to an asynchronous background task. |

### 2026-06-09 — Patchy monitoring target sync

| Commit | Summary |
|---|---|
| `_working-tree_` | Synced Patchy monitoring with enabled source targets so added/enabled targets show monitoring as active, healed older saved settings on load/save, and removed the Run Now monitoring control strip above the targets list. |

### 2026-06-09 — Cloudflare token verification feedback

| Commit | Summary |
|---|---|
| `_working-tree_` | Preserved detailed Cloudflare token verification failures and normalized pasted `Bearer`/`Authorization` token headers so adding a token reports Cloudflare's actual error instead of failing with generic authentication/header states. |

### 2026-06-04 — Shutdown QoS + Discord payload safety

| Commit | Summary |
|---|---|
| `_working-tree_` | Removed the blocking termination semaphore by letting AppKit wait for async tunnel shutdown, serialized Discord embed payloads to `Data` before async REST calls, and removed stale classic `AppIcon.appiconset` files so the app stays on the `SwiftBot.icon` Icon Composer path. |
| `_working-tree_` | Cleared targeted Xcode/Swift warnings: updated generated project upgrade metadata via XcodeGen, removed archived OAuth placeholder encoding, dropped redundant awaits, modernized local IP C-string decoding, and marked the animated delete mutation result intentionally unused. |

### 2026-06-03 — Sweep pinned notice analytics + controls

| Commit | Summary |
|---|---|
| `_working-tree_` | Added opt-in 7-day rolling voice averages to Sweep pinned embeds, editing the original pinned notice in place with non-notifying user mentions. Modernised Sweep row actions with compact Try/Run Now controls, added a pencil edit button, and changed clear-channel iconography to `rectangle.stack.slash.fill`. |

### 2026-05-27 — 6+ commits landed

| Commit | Summary |
|---|---|
| `_refactor_` | Refactored overloaded `VoiceRuleEvent` struct to type-safe `SwiftBotEvent` enum with bridge properties. Conformed to SwiftLint associated values count rule. |
| `dae7c01` | Terminology cleanup: "Workflows" → "Automations", `RuleAction` → step naming. `AutomationEngine` → `AutomationService`. |
| `6357bc0` | DM testing (8/8) + absolute expiry timestamp support in setup DM. |
| `1d3bd71` | DM polish: priority game medals + expired-code hint. |
| `16a238e` | MESSAGE_CREATE single-parse pipeline (Priority 1 Phase 1). |
| `c2c1b10` | Apple-only AI consolidation (–1051 LOC net). OpenAI/Ollama/image-gen archived. |
| `b9daeba` | "AI Bots" → "AI" rename + `apple.intelligence` SF Symbol. |
| `981fc7e` + `50619f9` | Apple Intelligence UI revamp + personality picker + `fadingEdges`/shared UI primitives (user). |
| `75d712d` | Add `ROADMAP.md` to repo + AI_CONTEXT requires keeping it current. |
| `03b85db` | Admin HTML cleanup — stripped dead OpenAI/Ollama/image-gen panels and selectors. |
| `_next_` | Purged `FoundationModelsSpikeTests` + renamed internal `aiBots` → `appleIntelligence` across Swift, JSON, and admin HTML. |
| `_ledger_` | Implemented persistent automation execution log history (`automationLog` array capped at 500 entries). |
| `_harness_` | Constructed isolated E2E webhook DM integration test harness with isolation and mock URLSession injection. |
| `_purge_` | Cleaned up all stale comment references to `VoiceRuleEvent`. |
| `_precedence_` | Implemented Typed Trigger System (Option 2) and Spam Moderation Filters (Option 3) with strict moderation execution precedence and full SwiftUI editor integrations. |
| `_simulation_` | Implemented Rule Simulation & Execution Tracing (dry-run engine, simulation fields, and Tahoe-style simulation view). |
| `_manual-intro_` | Added an opt-in manual `/announce join` voice intro using the existing auto-join intro scheduler, with native and admin UI controls. |

**Key decisions**

- **Bypassed SwiftLint associated values limit via sub-payloads** — Grouped associated values of `.message` and `.mediaAdded` into `MessagePayload` and `MediaPayload` structs, keeping case counts within SwiftLint’s `enum_case_associated_values_count` limits while maintaining type safety.
- **AI multi-provider removed by design** — Apple Intelligence is always present on the macOS 26 target, no API keys, no billing. Trade-off accepted: no fallback if Apple model regresses or is offline.
- **EventBus Phase 2 deferred (YAGNI)** — the cascade in `handleMessageCreate` is chain-of-responsibility, not fan-out. Bus subscribers don't model exclusive branches well. Revisit when a 3rd genuine subscriber emerges.
- **Roadmap revised in place** — many original items were either already done (MainActor reduction, EventBus existence, parser structure), based on misdiagnoses (duplicated rule eval), or removed by the Apple-only design change (provider racing, etc.).

---

## Deprioritised Until Foundations Stabilise

- Massive moderation expansion
- Advanced clustering/failover
- Large web admin systems
- Additional analytics complexity
- More service types
- Enterprise-style features

---

## Engineering Philosophy

SwiftBot should feel like:

- a polished Apple-native application
- a modern automation environment
- a macOS-first experience

NOT:

- a web dashboard
- a Discord control panel
- a ported Electron-style interface

The architecture should prioritise:

- strong event flow
- actor safety
- modular systems
- clean orchestration
- native UX consistency
- long-term maintainability

---

## Success Criteria

The platform should eventually achieve:

- Single normalized event pipeline
- Stable async orchestration
- Minimal MainActor contention
- Consistent Tahoe-native UI
- Fully polished onboarding
- Reliable DM lifecycle
- Extensible automation architecture
- Easier AI-assisted development
- Easier contributor onboarding
- Lower regression risk

- 2026-12-11: Added explicit per-server THE FINALS rank emoji installation under Game Tracker → Announcements. Bundled 21 official leaderboard originals with hashes/provenance and licence caveat; checks Create Expressions/capacity, reuses owned badges, preserves output gates, renders destination-specific badges in posts/previews with Unicode fallback. Clarified Rank/Session preview-only controls. Debug build and 115 focused tests passed; local preview only, no live uploads or publishing.

- 2026-12-11: Added dev-only `RANK_ARTWORK=1` AdminPreview mode using bundled official artwork, the real Swift renderer and clearly labelled example Discord links for combined sample companions. Isolated renderer binaries per preview port to prevent concurrent compiler output collisions. Browser verified three loaded rank images and linked headings; no Discord sends.

- 2026-12-11: Reduced rank emoji installation from 21 division badges to six league badges to save 15 server slots. All divisions share their league emoji, full division names stay in text, installer UI and local artwork preview reflect six slots. Uses representative division-1 originals plus Ruby; no live emojis deleted or uploaded.

### 2026-12-11 — SwiftBot 2.0.1 release preparation

- User authorized build/version bump and stable publication through ShipHook Developer. Prepared 2.0.1 (2026121120), regenerated Xcode settings with no unrelated drift, and curated release notes including Ruru beta and the unresolved Apple Passwords notification. Sparkle validation passes with the expected prior-release feed warning; bundled cloudflared is current (2026.12.0). ShipHook will generate the release feed and versioned HTML from the published artifact.

- Release preflight: Debug app build and all 1,027 tests passed after updating legacy mesh/wiki test helpers for encrypted response bodies; production crypto unchanged. Built Info.plist verified 2.0.1 / 2026121120 with unchanged Sparkle feed/key. Live feed remains 2.0 / 2026121111 pending ShipHook publication.

### Highlighter coaching and task controls

- Added paired task target selection, date-scoped coaching and reel commands, short coaching clip previews, private progress, explicit post confirmation and external coaching usage approval with image-scope disclosure.

- Fixed Highlighter slash-command access for administrators in other channels of the paired Discord server. Kept posting and feedback bound to the configured channel and distinguish permission, pairing and server-scope errors.

- Added private Discord action, task-server, recording and output pickers with pagination, selectable coaching and external-review workflows, named progress cards, review previews and confirmed sharing to the configured channel.
