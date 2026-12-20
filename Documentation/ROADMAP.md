# SwiftBot — Engineering Priorities & Roadmap

**Version:** May 2026 (revised 2026-05-27)
**Platform:** Native macOS App (Swift + SwiftUI)
**Target OS:** macOS 26+ (Tahoe)
**Architecture Direction:** Apple-native, actor-safe, service-oriented, event-driven

> **Convention:** `~~strikethrough~~` = done, removed by design, or YAGNI-deferred. Plain `[ ]` = genuinely open. `[ ] (blocked: …)` = open but waiting on something external.

## Recent Engineering Log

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

### 2026-12-16 — Compact wiki cards and inline links

- Lookup ranks short facts using page type and infobox labels. Details shows the longer summary, larger image and remaining fields. The requester can switch views in place. Other readers and alternative page selections get private replies. SwiftBot keeps up to 128 button sessions in memory for one hour. Wiki links continue to work after a restart.
- In Lookup, use **Discord → Inline wiki links → Choose channels** to enable a single link such as `[[Monaco]]` in a guild text message. No channels are selected by default. The usual game routing applies. The editor previews both views and promotes the next fact when you hide a field.
- Scoped THE FINALS parsing to the infobox so site navigation cannot become Notes. Verified FCAR, Monaco, Nuketown and Ancient City using public wiki reads. Tested button privacy, card ranking, opt-in settings and the editor in Chromium and WebKit. No Discord posts or deployment.

### 2026-12-16 — Game-aware Lookup

- Rebuilt the Add Game flow around a wiki link, editable command and Discord preview. Added Call of Duty to the starters. Existing sources, commands, aliases and advanced settings keep their storage format.
- The automatic `/lookup` command, prefix equivalent and autocomplete use the requester's current game, then a majority of recognised games in their voice channel, then the primary game. Discord presence stays in memory per server. Existing custom `/lookup` commands and automations retain priority. AI wiki reads use the named game first and restrict cached results to the chosen source.
- Live checks returned game cards for Nuketown, Ancient City and Monaco. A qualified map article now takes precedence over a disambiguation page. The focused Xcode run passed 100 regression tests and one temporary live check. All 18 WebUI unit tests passed. The 198 browser checks had one timing failure in the new rollback assertion. Corrected the selector and passed all 102 checks in the affected suites in Chromium and WebKit. No live Discord changes.

### 2026-12-16 — Browser voice preview

- Local working tree. Added a browser-only preview of Announcer’s unsaved reading voice with a bounded, admin-only WAV response. Kept Discord Test separate. [Usage and validation](VOICE_AUDIO_VALIDATION.md#voice-previews-in-the-webui).

### 2026-12-16 — Optional Kokoro voices for Announcer

- Local working tree. Added Mac-only pack installation, preview, disable and removal in Settings → Speech. The existing WebUI Announcer editor lists each enabled voice and preserves unavailable selections across failover. The embedded SwiftBotSpeech XPC service runs Kokoro Core ML separately from Discord and uses the existing PCM validation and fallback path. [Validation and removal](VOICE_AUDIO_VALIDATION.md#optional-kokoro-speech-on-macos).

### 2026-12-16 — Announcer level, pacing and endurance

- Added speech-only gated RMS leveling, constrained-route bitrate policy, receiver-report simulation, opt-in music settings, reusable packet storage and extra Voice Transport metrics. The integration run used the local Opus package through a temporary workspace. The project pin remains 0.2.1.
- An accelerated run exposed packet replay when a participant departure paused active playback. The new bounded roster wait keeps the cursor and rechecks authorization. The rerun delivered exactly 15,000 packets for 2,000 announcements. All 133 selected Debug tests passed. See [audio validation](VOICE_AUDIO_VALIDATION.md) for the configuration, results and remaining live checks.

### 2026-12-16 — Opus playback and Announcer audio

- Voice playback now interleaves planar stereo correctly, reuses one PCM buffer per utterance and clears the final frame’s unused samples. The encoder requires 960 frames per channel for the 20 ms RTP clock.
- Announcer uses maximum-quality sample-rate conversion and bulk PCM copies. Playback drains the codec’s measured delay before the five Discord silence packets, adding at most one 20 ms frame for the current profiles. An encrypted loopback verified the final 5 ms of a test tone. All 94 selected playback, TTS and Announcer tests passed with the existing pin.
- The local Opus candidate enables Xiph’s NEON implementation on Apple silicon. Seven alternating 5,000-frame Release runs per implementation measured median encode times of 259.3 µs for generic C and 200.8 µs for NEON on the same Mac. These are synthetic benchmark results. A separate synthesized speech check produced the same total encoded byte count and comparable waveform error.
- SwiftBot still pins swiftbot-opus 0.2.1. The local fork preserves encoder settings across resets and validates native buffers. Its 28 tests passed in Debug, Release and AddressSanitizer. A separate local harness exercised all three SwiftBot encoder profiles and every final frame length in both layouts with the modified fork. A published, validated package revision and live listening checks are still required before rollout.

### 2026-12-16 — Ruru 0.3.0 integration candidate

- Integrated the two newer upstream commits through `b43314f2`. SwiftBot 2.1.0 build 2026121619 pins RuruClient at `01ebe5547ef6d065861514c10e73bd9f9950fe80` in the project, resolved graph and notices. Local verification used a process-scoped Git mapping for the candidate revisions, including the separate voice dependency. Public availability of that dependency remains with its owner.
- Switch and Quit share a 45-second limit for the final checkpoint. Both require an exact receipt, the same live lease session, matching recipient key and a fresh decision naming the intended successor. A failed transfer cannot authorise an early release. Incomplete imports withdraw readiness and require a fresh verified snapshot. Pairing checks the saved connection by reading it back.
- Discord REST requests are cancelled at the monotonic deadline even without another coordinator callback. Gateway voice-state and presence updates recheck the captured generation before dispatch. A later grant cannot revive a queued sweep. Already accepted external work cannot be recalled.
- All 1,133 hosted tests passed against the pinned graph including the local voice helper. A separate isolated rehearsal used the actual standby sync pass and final confirmation, checked a failed credential readback followed by recovery, and moved from term 1 to 2 before Stop. The rehearsal used a disposable application profile. Independent physical Macs, real Keychain, WAN, external output and signed updates still require acceptance.
- A follow-up snapshot including the stereo padding test passed all 1,134 hosted tests and built unsigned arm64 Release. Xcode ran out of disk space saving diagnostics after the first run. The repeat completed with diagnostics disabled. All 18 WebUI unit tests passed. Sparkle and notice checks passed against the existing published feed and dependency graph. Voice development continued separately after this snapshot.
- The 19:59 NZDT snapshot with the additional voice tests passed all 1,145 Debug tests using the same resolved file and swiftbot-opus 0.2.1. After publishing the [Ruru candidate](https://github.com/johnwatso/ruru/tree/codex/ruru-0.3.0), a fresh Xcode package resolution with the repository cache disabled fetched `01ebe55` from GitHub. Only libdave-swift used a local Git mapping. The same SwiftBot sources built unsigned arm64 Release and passed the notices check against those fresh checkouts. Ruru's randomized pause drill still exposed a late synthetic action at an unfenced receiver. Hold unattended cutover pending review and independent site testing.

### 2026-12-16 — DAVE and Announcer reliability candidate

- SwiftBot now pins local libdave-swift 5.0.0 candidate `941970ae`. A clean remote checkout needs this commit published first. Voice uses revisioned participants, strict encrypted media gates, bounded recovery and the current Discord output grant. Announcer drops obsolete batches after a session clear.
- Replaced the bundled OpenSSL 3.0.7 with 3.5.10 LTS. Two clean Xcode 27.0 builds on the same Mac matched byte for byte at different paths. Cross-host CI and live Discord checks remain outstanding.
- Both arm64 builds and all 1,111 Debug tests passed with the rebuilt local MLS peer enabled. See [evidence, release gates and rollback](DAVE_REMEDIATION.md) for native build constraints and required live testing. No deployment.

### 2026-12-16 — Ruru managed services development build

- Standalone remains independent. New multi-Mac setup uses Create Service or Join Service. Managed instances wait for Ruru selection, verified shared state and an unexpired lease before opening Discord. Legacy workers remain paused. Existing peer deployments need an explicit migration.
- Added installation-bound pairing, encrypted outbound checkpoint exchange, Keychain readback, handover on Quit, manual transfer and per-service return under Ruru control. Ruru Stop persists for every instance. Managed mode suppresses independent peer elections and competing role actions. Legacy compatibility paths remain in the tree.
- Xcode passed 131 selected tests in an isolated, ad-hoc Debug host with separate app storage, including Stop during acquisition, worker startup, managed selection, checkpoint validation and transport checks. The complete SwiftBot suite, live Discord, real Keychain, signed Release, large sync, actual WAN handover and performance remain unverified.
- This earlier build used the sibling `../ruru` package. The integration candidate above replaces it with a revision pin. See `Documentation/MANAGED_SERVICES.md` and `Documentation/RURU_SWIFTBOT_PLAN.md` in Ruru for recovery and cutover. The current SwiftBot target requires Apple silicon and macOS 26. The Intel macOS 15 Mini cannot be the second bot host. No rollout. Passkey-only Ruru management is the next plan. A standalone Ruru Agent remains deferred.

### 2026-12-16 — Native onboarding

- Working tree on base `f63b873d` uses the installed app icon in both setup panels. Cloudflare onboarding tracks token checks, domain lookup, tunnel setup and DNS with animated symbols, VoiceOver announcements and Reduce Motion support. Web Interface shows runtime status. All 1,098 Debug tests passed with Cloudflare requests mocked.

- Working tree on base `f63b873d` shares the native setup layout with SwiftMesh pairing, Ruru approval and connection confirmation. SwiftBot verifies the bot, checks server membership, collects local sign-in and offers Cloudflare in step four. Keep Local is the default for new setups. Reruns preserve active tunnels and onboarding refuses DNS or tunnel conflicts.

### 2026-12-16 — Authorization and resource limits

- Restricted Sweep commands to the invoking server and revalidated administrator sessions when access rules change.
- Scoped recording access, bounded media seeks and remote imports, and authenticated SwiftMesh conflict responses.

### 2026-12-16 — Native Integrations

- Working tree on base `a5c90cbd` uses [shared rows and configuration sheets](DESIGN.md#native-integrations) with appearance-aware companion icons. All 1,084 Debug tests passed, including artwork packaging and status coverage.

### 2026-12-15 — Native macOS console

- Working tree on base `e4843235` removes nested panels, keeps the custom sidebar with system sizing and View menu commands, and improves search, switch labels and Reduce Motion support. See the [native design guide](DESIGN.md#current-native-console-baseline--2026-12-15). All 1,082 Debug tests passed.

### 2026-12-15 — WebUI Overview

- Working tree on base `99ea7ab5` puts critical issues first, brings voice and activity forward, and adds weekly trends and daily totals above expandable diagnostics. See the [phone](WebUI-Audit/remediation/overview-2026-12-15/overview-390.webp) and [desktop](WebUI-Audit/remediation/overview-2026-12-15/overview-1440.webp) comparisons.

### 2026-12-15 — Expressions reliability review

- Working tree on base `99ea7ab5` tightens [Discord backup verification and capacity checks](EXPRESSIONS.md#discover-external-expressions), filters replacements before pagination and keeps discovery usable after a provider change.

### 2026-12-15 — WebUI space and density

- Combined the Commands switch and count, used two columns on wide lists and tightened Activity, Overview, Expressions and laptop navigation. [Compact density](WEBUI_DESIGN.md#density) now reduces row and summary padding while preserving control sizes.

### 2026-12-15 — Game Tracker redesign

- Implemented Players, Games and Defaults following the [GUI audit](WebUI-Audit/GAME-TRACKER-2026-12-15.md). Fixed profile creation, scoped Discord posts to game and provider, matched sessions by member and game, and isolated incomplete providers. See the [screenshots and guide to adding a game](WebUI-Audit/GAME-TRACKER-IMPLEMENTATION-2026-12-15.md).

### 2026-12-15 — WebUI enters maintenance mode

- Adopted the [verified playback, session and startup results](WebUI-Audit/LIFECYCLE-2026-12-15.md) from `6c612f5f` as the maintenance baseline. Use the [WebUI change workflow](WEBUI_DESIGN.md#11-enforcement--change-workflow) for fixes and requested features.

### 2026-12-15 — Streaming timeline, request cleanup and startup

- `735e105d` keeps the source duration through a delayed probe and tests playback and native clip export. `7b347eef` clears JSON deadlines and adds repeated-session coverage. `e435dd56` shares the first media read on demand, reducing Overview startup from 14 API reads to 12.
- `ffc8ce7a` consolidates shared status and dialog styling. `a129a70d` adds six permanent visual scenarios. See [measurements, tests and screenshots](WebUI-Audit/LIFECYCLE-2026-12-15.md).

### 2026-12-15 — WebUI requests, shared editors and navigation

- `da4da0a8` centralises API requests and session expiry. `01889caa` makes failed Recordings filters recoverable and defers export availability checks to Recordings. `47259cf0` keeps the Commands switch mounted across navigation and measures retained browser resources.
- `199c6763` removes conflicting dialog styles. `1fdba7f9` and `2444b7c6` share editor controls and separate rendering from event handling. `d434d518` prevents overlapping notices. `440a36d2` enforces request and template ownership and startup limits. See [verification, limits and screenshots](WebUI-Audit/RELIABILITY-2026-12-15.md).

### 2026-12-15 — Voice startup and Rewind backup exclusion

- `ca3728d6` configures the text watcher before the first message. `8410fe33` replaces timed backup retries with a synchronous directory marker and fresh Foundation verification. See [failure reproduction and repeat tests](WebUI-Audit/SURFACES-2026-12-15.md#native-follow-up).

### 2026-12-15 — Overview, authentication and member WebUI

- Moved the three controllers out of the shell. Fixed weekly activity recovery, refused sign-out, passkey removal confirmation, launcher focus and stale member reads. See the [browser verification and paired screenshots](WebUI-Audit/SURFACES-2026-12-15.md).

### 2026-12-15 — WebUI shell and feature ownership

- Removed unreachable pages and retired dashboard controls, consolidated routing and polling, and moved Automations, Settings and Commands into their feature scripts. Fixed retry after refused edits. See the [six-batch verification report](WebUI-Audit/SHELL-2026-12-15.md).

### 2026-12-15 — WebUI Preferences

- Retired the browser account’s motion override. CSS and scripts follow the system setting. [M11 verification and screenshots](WebUI-Audit/REMEDIATION.md#system-motion-and-preferences).

### 2026-12-15 — Recordings, Game Tracker and CSS

- Moved both controllers into their own view scripts, fixed playback after Back and Game Tracker save recovery, and removed the final nine CSS priority overrides. See the [verification report](WebUI-Audit/VIEWS-2026-12-15.md).

### 2026-12-15 — WebUI maintenance

- Removed hidden dashboard artwork, consolidated editor choices, moved four controllers into view scripts and fixed duplicate reads, delayed alerts and retry handling. The [maintenance report](WebUI-Audit/MAINTENANCE-2026-12-15.md) records measurements, paired captures, Rewind verification and remaining work.

### 2026-12-15 — WebUI workflow audit

- `5e49e24` addresses H01–H06 and M01–M04 with shared editor actions, distinct hub history, keyboard focus retention and dedicated Analytics and Rewind views. The [implementation report](WebUI-Audit/IMPLEMENTATION-2026-12-15.md) links the checks and 39 paired screenshots.

### 2026-12-15 — WebUI architecture and debt pass

- Second, non-redesign pass on top of the remediation baseline; every change, measurement and remaining item is in the [remediation checklist](WebUI-Audit/REMEDIATION.md#architecture-and-debt-pass-2026-12-15). Removed verified-unused code, styles, tokens and `standby 2.html`; merged the Announcer's channel picker into the shared picker with a `.tertiary-action` Show more; routed every request through `SwiftBotAPI` (refused writes no longer show raw JSON); moved status text to `--status-*` tokens (M7); scoped Overview's timers to its lifecycle; fixed a `#modalBody` listener leak; moved the picker and Sweep into modules. `index.html` is 1,358 lines shorter and the CSS 672 declarations smaller. Included in `9d090ed`.

### 2026-12-14 — WebUI audit remediation

- Implemented the audit's roadmap, starting with Vault selection safety (C1) and collections (H9). Each issue's status, files, tests, limitations and before/after evidence: [remediation checklist](WebUI-Audit/REMEDIATION.md). Added a Chrome and WebKit regression suite and a declaration-level drift guard (`Tools/AdminPreview/regression`). Updated `WEBUI_DESIGN.md`, `AI_CONTEXT.md` and `AGENTS.md`.
- Batch 2 closed the remaining items except M7's historic debt: every view read uses one loading/error/Retry contract and filtered-empty states are distinct (H6); one search width, 24px targets, one section rhythm, label-in-name, mounted tabs, reduced-motion Replay and count-ups (M1, M5, M8–M11); readable accent text for every accent (`--accent-ink`, H8); Lucide-only glyphs and removal of the unused Tabler asset and route (L2, L3). Added `.github/workflows/webui.yml` to run the guard and browser suite in CI.

### 2026-12-14 — WebUI design system audit

- Reviewed `7d99c0e` in Chrome and WebKit. The [audit and screenshot evidence](WebUI-Audit/README.md) prioritize Vault selection safety, readable menus, keyboard access and shared layout rules. No production changes.

### 2026-12-11 — Independent Security Audit Remediation & Release Prep

- Completed repository-level security remediation (`SECURITY_REMEDIATION.md`, `AUD-01`–`AUD-22`): restricted `POST /v1/tunnel/hostnames` to loopback + configured domain + approved companion ports and persisted `additionalTunnelHostnames` only after Cloudflare tunnel/DNS success; added reusable `OutboundURLValidator` (IPv4/IPv6/DNS/no-redirect SSRF defense) across WikiBridge, Automation webhooks, and `MeshWitnessClient`, replacing `NSAllowsArbitraryLoads` with `NSAllowsLocalNetworking`; added interactive `NSAlert` confirmation for `swiftbot://swiftminer-pair` deep links and required HMAC on `/v1/users` and `/v1/users/:id/dm/test`; enforced peer-IP checks and per-IP rate limiting on `/auth/local/login`; locked down `/assets/games/*`; added NIO TLS connection cap, request deadline, and strict CL/TE framing; required CSRF on `/auth/logout`; escaped `gamePillHTML`; moved test helpers into `#if DEBUG`; added ReDoS guard + regex cache to `AutomationService`; set `0600`/`0700` on TLS/ACME private keys; switched `KeychainHelper` to in-place `SecItemUpdate` + `*ThisDeviceOnly` and immediate plaintext scrubbing; removed unverified Homebrew `cloudflared` fallback; authenticated SwiftMesh query strings, sealed resync/wiki-cache/sweep-policies responses, and hardened handback/leader-changed control plane.
- Refreshed `CURRENT_PROJECT_VERSION` to `2026121119` (keeping `MARKETING_VERSION` `2.0`). Validation: 76/76 targeted security, auth, and cluster tests pass (`SecurityAuditRegressionTests`, `AdminWebServerAuthTests`, `ClusterSecurityTests`).
- [ ] *(Optional future hardening)* **macOS App Sandbox migration (`AUD-01` defense-in-depth):** Enable `com.apple.security.app-sandbox` across SwiftMiner → SwiftBot → Ruru without changing the Mac Studio administrator account. Requires Sparkle 2 XPC services (`Downloader` + `InstallerLauncher`), re-signing bundled `cloudflared` with Developer ID + `com.apple.security.inherit`, security-scoped bookmarks for Recordings and manual TLS cert import, replacing `/usr/bin/shortcuts` enumeration (and `/usr/bin/ditto` + broad `apple-events` in SwiftMiner), replacing `com.example.swiftbot` bundle ID, and one-time container data migration. Note: App Sandbox blocks OrbStack Docker socket and host filesystem access, but `127.0.0.1` HTTP services (e.g., local banking app) still require their own authentication.

### 2026-12-11 — Discord post editor and combined ranked updates

- Clarified that Rank update/Session switches only the preview, while Automation controls sending. Found the official Embark leaderboard PNG set and inspected/downloaded all 21 divisions locally with source URLs/hashes; artwork remains outside the app pending the distribution/Discord emoji approach.

- Follow-up: ranked player headings now read `Player name | @Discord account` for linked profiles across Card, Compact and Minimal. Unlinked profiles keep their name; mention permissions still follow the existing ping setting.

- Investigated per-player Card embed repetition, Compact's unbounded fields, a check-admission race during club sync, deferred baseline saves, overlapping editor columns, stale single-player previews and premature test-send success.
- Reworked ranked rendering into packed player sections with one shared title/footer, explicit rank transitions, selected stats/progress and leaderboard direction. Sessions no longer repeat default summaries/fields. Added a durable prepared-post journal, stable retry nonces, immediate per-message baseline receipts, fail-closed journal reads and an operator review path for old ambiguous sends.
- Fixed responsive editor panes, draft preview refresh and dismissal, selected test-player persistence, combined samples, and awaited test-send results. Rank artwork research could not establish a usable official rank-icon set; uses Unicode league symbols with text fallback and no third-party hotlinks. See `GAME_TRACKER_POSTS.md` for provenance, behavior and delivery limits.
- Validation: final Xcode Debug build/test run passed **107 tests, zero failures**, covering the renderer, THE FINALS evaluator, metrics/providers, sessions, API update validation and Discord transport. Browser checks covered combined/single previews, session output, selected player, Save/reopen, Cancel and narrow-screen scrolling. Inline JavaScript and whitespace checks pass. Existing unrelated lint warnings remain; no new scoped lint warnings.
- Work is isolated on `codex/game-tracker-posts`, based on the prior unpublished WebUI fixes. No release metadata, live service or Discord channel changed; browser Send test was exercised only against the local fixture server.

### 2026-12-11 — Restore WebUI appearance after 2.0

- Follow-up: removed animated sidebar scroll masks and the sidebar entrance effect; restored a visible thin scrollbar and stronger 12pt theme-aware section headings. Scrolling workspace cards and buttons now tint the wallpaper without moving backdrop-blur layers; stationary sidebar/dialog glass remains. These changes address suspected compositor seams; transient artifacts on the user's Safari still need confirmation on that device.
- Made Game Tracker post settings discoverable with a header button and an Announcements row above the player list. Added layout-specific explanations, including Compact's combined rank card and the same-check/game/channel grouping rule. No rank grouping or saved settings behavior changed.
- Validation: local Game Tracker and Recordings page/sidebar scrolling, light/dark heading colours, narrow-screen shortcut placement, and the Compact dialog explanation checked in-browser. Confirmed no sidebar mask or visible workspace backdrop-filter layers. Inline JavaScript syntax and whitespace checks pass; no push or publishing.

- Compared `v2.0` with `v1.27.8` after reports of missing theme colours, profile picture, and artifacts. Restored the selected wallpaper behind the workspace, the coloured page-header icon tiles, and the Overview profile picture hidden by the operator-density overrides.
- Follow-up on dark Overview cards: removed 2.0's workspace-fill override so cards again use the existing theme surfaces (8% white in dark mode, verified in the browser). Preserves wallpaper tint and restores separation from the background.
- Fixed desktop Overview status and weekly-usage cards being forced below their content height. Reproduced status rows painting beneath the following cards at the two-column desktop breakpoint; the panels now use their content height while live lists retain their scrolling behavior.
- Checked the local fixture preview in light/system and dark themes, Aurora and Forest wallpapers, Blue and Pink accents, and a narrow viewport. Confirmed the avatar loads, workspace stays transparent, status cards do not overlap, and weekly usage has no internal overflow. Inline JavaScript syntax and whitespace checks pass. Changes remain local on `codex/webui-theme-regressions`; no release metadata or publication changed. Other reported artifacts still need matching to the user's examples.

### 2026-12-11 — SwiftBot 2.0 stable release live

- ShipHook job `13BA9D1F-D8D7-41E0-93F4-8FA3091FCCF5` completed publication of source `771209c` as stable `v2.0`, build `2026121111`. ShipHook regenerated the notes and appcast in `ad7c6e4`; the release and canonical GitHub Pages Sparkle feed are live.
- Downloaded the published ZIP and verified its size, GitHub SHA-256 digest, Sparkle Ed25519 signature against the trusted app key, Developer ID code signature, notarization staple, and bundled version/build/feed/key. Ruru beta limitations and the unresolved Apple Passwords username notification remain in the live release notes and GitHub release body. The appcast currently has no release-notes link; notes are available on the website and GitHub release.

### 2026-12-11 — Retry stable publication with generated release notes

- ShipHook job `433EE204` archived, signed, notarized (Apple Accepted), and stapled build `2026121110`, then failed before release creation because its publisher copied `docs/release-notes/2.0.html` onto itself. No 2.0 GitHub release was created.
- At the user's suggestion, removed the versioned notes source so ShipHook can use its supported commit-message fallback. The original HTML remains in `cfc83af`; the complete curated text, including Ruru beta and the known Apple Passwords notification, is carried in the retry release commit. ShipHook will recreate the published HTML and appcast. Build remains `2026121111` for this hour's retry.

### 2026-12-11 — SwiftBot 2.0 stable release preparation

- User authorized stable publication through ShipHook. Refreshed the build number to `2026121110` in Auckland time, retaining marketing version `2.0`; regenerated the project and added the visible build to the release notes. Ruru stays labelled beta and the unresolved Apple Passwords username notification is documented as a known issue.
- Debug preflight build passed and its Info.plist matches the refreshed version/build and unchanged Sparkle feed URL/public key. Sparkle validation passed with the expected 1.27.8 prepublication feed warning. Preparation used a clean worktree based on `bb34230`, excluding untracked duplicates. ShipHook owns signing, notarization, release artifacts and the live appcast.

### 2026-12-11 — Prepare source-only GitHub push

- User authorized pushing local `main` while deferring all publishing. ShipHook Developer confirms **Managed · Manual Releases**. The push-tip commit carries `[skip ci]` to suppress GitHub's automatic website deployment and `[shiphook skip]` to mark the source sync as non-release work. No ShipHook build/check/publish endpoint or release action is requested. Untracked local duplicate files are excluded from the commit and push.

### 2026-12-11 — Merge SwiftBot 2.0 into local main

- Fast-forwarded local `main` from `c66e8d7` to `96715f6` (`SwiftBot_2.0`) after the validated blocker fixes and fingerprint hover update. The app tree is identical to the reviewed feature branch; the full suite previously passed 994 tests and the final UI build passed. No push, ShipHook request, deployment, or publication was performed; `origin/main` remains at `c66e8d7`.

### 2026-12-11 — Resolve 2.0 blockers and improve passkey sign-in

- `42bd662` merges current main (`c66e8d7`) into `SwiftBot_2.0`; main itself is unchanged. Resolved the server/WebUI/version conflicts and removed identical security helper/test duplicates produced by the automatic merge. Kept 2.0's runtime UI, marketing version `2.0`, refreshed build `2026121100`, and main's stable feed/release-note history.
- `fdad296` makes webhook Keychain failures reject edits, execution admission, journal writes and plaintext mesh snapshots. Legacy migration failures preserve their files for retry; partial per-rule Keychain writes are cleaned up. Added failure-path and replication regressions. Regenerated cloudflared acknowledgements for `2026.12.0`.
- Full Xcode validation passed **994 tests, zero failures/skips**. A transient Rewind backup-exclusion failure during validation exposed a stale URL resource cache; the getter now reads fresh metadata, with a regression for sequential toggles within one actor turn. Verified the built Info.plist and Sparkle URL/key. Generator, JavaScript and whitespace checks passed; stable-feed version mismatch remains expected until ShipHook publishes.
- Passkey sign-in now has a rounded glass button and fingerprint icon beside Discord, verified in a 390 × 844 browser preview. Sign-in behavior is unchanged.
- Follow-up: the fingerprint turns pink on hover and keyboard focus, with a short color transition; the button label retains its usual color.
- Apple Passwords notification remains under investigation. Read-only JohnStudio checks show a successful SwiftBot passkey login on `1.27.8`; its page issues no credential-update signals. Server and browser-flow checks keep SwiftBot passkeys scoped to SwiftBot. The screenshots show a Discord username-update notification and a separate existing SwiftBot credential; they do not establish the cause of repetition. No credentials, live app, or service were changed. No push, merge into main, or publishing was performed.

### 2026-12-11 — SwiftBot 2.0 merge readiness

- `_working-tree_` (reviewed `548054f` against `origin/main` at `c66e8d7`): labelled Ruru integration and Preferred Primary as beta in the 2.0 release notes and documented incomplete setup, backup enrollment, failover, and return. Ruru beta gaps are accepted limitations for this merge review.
- Refreshed the build number to `2026121023` at the time of the release-prep edit and regenerated the project; marketing version stays `2.0`. Consulted ShipHook Developer.app: publishing remains ShipHook's responsibility. No publish, remote build, commit, push, or merge was triggered.
- [x] Merge blocker fixed in `fdad296`: webhook Keychain-write failure previously left the secret URL inline and permitted saving it to ordinary JSON. The failure path now rejects persistence/execution and has regression coverage.
- [x] Merge conflicts resolved in `42bd662` and validated with the follow-up fixes. Main's stable feed and 1.x release-note history are preserved; ShipHook must generate the eventual 2.0 feed from its release artifact.
- [x] Cloudflared notice mismatch fixed in `fdad296`: regenerated the notices for bundled `2026.12.0`; the full suite passes.
- Validation: Debug app build passed; built Info.plist confirms `2.0` / `2026121023` and the expected Sparkle URL/key. Full Debug XCTest run: 985 tests, one failure (the cloudflared notice mismatch). Admin inline JavaScript and whitespace checks passed; Sparkle validation passed with the expected prepublication feed/version warning. Details and remaining live rollout checks are recorded in `Documentation/MERGE_READINESS_2_0.md`.

### 2026-11-27 — SwiftBot 1.27.7: finals.id Team key, session stats, weekly club recap

- [x] Optional finals.id Team key alongside the personal key (`GameProviderConnectionSettings.teamToken`, Keychain `game-provider-team-token-finalsID`, SwiftMesh `gameProviderTokens["finalsID.team"]`). Rank and session requests try the team key first and fall through on 401/403/404 (`AppModel.firstVisible`); `/v1/me`, club sync, roster fallback and the recap stay on the personal key. Set from Game Tracker › Connections in the WebUI.
- [x] Session posts use `/v1/profiles/{u}/sessions` (overlapping the Discord session ±5 min): SR change (`rsDelta`) and top weapon added; rounds remain the fallback. `{sr}` session-title placeholder.
- [x] Weekly club recap from `/v1/analytics/clubs/{id}?window=7d`, posted with the daily check on a chosen weekday or on demand ("Post now"); remembers the last club rank for week-on-week movement.
- [x] 1.27.6 (team key alone) was never published; 1.27.7 (build 2026112715) shipped through ShipHook with all three. Feed `docs/appcast.xml` at 1.27.7 / 2026112715; release notes rewritten afterwards.
- [ ] Always-present, linked finals.id credit on rank and session posts (CC BY-NC-SA attribution); custom footers can currently drop it.
- [ ] Not yet verified against a real finals.id Team key: confirm Max's profile, rounds and sessions read through it.

### 2026-11-27 — SwiftBot 1.27.5: finals.id club roster and club sync

- [x] Diagnosed tracked teammates showing "Rank hidden": finals.id personal keys now read only the key owner's own profile; every other profile, rounds, search and leaderboard request answers 403. The key owner's club roster (`/v1/clubs/{clubId}`) is still readable and carries members' SR. Game Tracker now falls back to it on 403/404 (`FinalsIDAPIClient.clubRosterLookup`).
- [x] Added finals.id club sync (Game Tracker › Automation, `GameClubSyncPlanner`): adds named club members before every check, pauses synced leavers and resumes returners, never re-adds synced players the operator deleted, and changes nothing on an empty roster answer. Unit tests cover the planner and the roster fallback.
- [x] Fixed a Release-archive-only strict-concurrency error in `AppModel+WikiLookupReplies.swift` that failed the first 1.27.4 ShipHook run. 1.27.4 was never published; 1.27.5 (build 2026112712) shipped through ShipHook with all of it. Feed `docs/appcast.xml` at 1.27.5 / 2026112712; release notes rewritten afterwards to cover everything.
- [ ] Session summaries (rounds) still 403 for other players with a personal key; needs an approved finals.id Team/Service key or a per-player key.
- [ ] Port the finals.id changes to `SwiftBot_2.0` when that branch is ready.

### 2026-11-04 — Build without a sibling Ruru checkout

- ShipHook no longer needs `../ruru`: `project.yml` pins Ruru's public repository to commit `574cb55`, the same way `swift-webauthn` is pinned. A tagged `RuruClient` release can replace the pin later.
- With no sibling folder present, 52 focused tests and an unsigned Release build passed. The built Info.plist kept its version, build number, `SUFeedURL` and `SUPublicEDKey`. It was not run through ShipHook, and using the owner-location lookup will need a new pin.

### 2026-11-04 — Protect the Discord IDENTIFY limit

- Exceeding Discord's daily IDENTIFY limit ends all sessions and resets the bot token. A fresh IDENTIFY now reads `session_start_limit` from `GET /gateway/bot` first. With 20 or fewer left, the bot stays offline until the limit resets. If the limit can't be read, IDENTIFY proceeds as before.
- An invalid session (op 9) now reconnects with backoff instead of sending IDENTIFY immediately, which could loop on repeated rejections.
- Close codes Discord says not to reconnect after (4004, 4010-4014) now stop the gateway instead of retrying. The bot stays stopped and shows why until the token or intents are fixed and it's started again. Replacing the token restarts it, and the operator alert still fires after 5 minutes.
- The Cloudflare tunnel no longer gives up after 5 failed starts. It retries without limit, up to every 30 seconds, or every 5 minutes after Cloudflare refuses it, because the connector's log can't separate a temporary refusal from a permanent one. Not yet tested by cutting the internet on a real Mac. Ruru's own tunnel code still has the 5-start limit.
- Updated the bundled `cloudflared` from 2026.5.1 to 2026.10.7, keeping Cloudflare's notarized arm64 binary. DNS create and delete no longer need fields Cloudflare documents as removed (`zone_id`, and everything but `id` on delete). Checked with mocked responses and a local connector run, not against the live Cloudflare API or a live tunnel.
- `scripts/validate_sparkle.sh` now warns when the bundled `cloudflared` is behind Cloudflare's latest release. It only runs when someone runs that script, because ShipHook's build steps aren't configured from this repo. `THIRD-PARTY-NOTICES.md` now lists `cloudflared` and Ruru, and a test fails if the listed `cloudflared` version doesn't match the bundled binary.
- `DiscordGatewayConnectionTests` covers this with fake sockets. It has not been run against live Discord.

### 2026-11-04 — Stop sharing Ruru tokens through SwiftMesh

- Credential sync no longer sends or saves a Ruru connection, replacing the 2026-11-03 legacy inheritance. A standby holding a Primary's node-bound token would be refused at takeover, and a shared token could act as any node. A backup that already inherited a token must be paired again; nothing detects this yet.
- Native and WebUI copy now says Ruru does not guard a Standalone Mac, and warns against running the same bot on a second Mac. This is wording only: two Standalone Macs can still both connect to Discord.
- Target direction: no port forwarding, with SwiftBots on separate WANs. Ruru acts as a directory and SwiftBot performs its own sync. Removing the manual SwiftMesh setup controls should not land until a working replacement exists.
- Decision: support a two-Mac mode with Ruru on the failover Mac. If that Mac goes offline, for example in a power cut, the Primary should stay online. Ruru on that Mac cannot meet this alone. The design is unresolved between a small independent lease authority and an explicitly weaker availability-first mode, whose duplicate-action risk has no demonstrated time bound. A Discord liveness marker was considered and dropped. Not yet built or tested; it also depends on backup enrollment and sync.
- The focused AdminWebCopy, MeshReliability, MeshSealedResponse and Ruru settings suites passed under Xcode. No live Ruru, two-Mac or visual test was performed.

### 2026-11-04 — Remove manual SwiftMesh setup controls

- Removed role, network, transport-secret, handback and work-sharing editors from the native SwiftMesh settings and the WebUI. Both lead with Ruru; existing mesh configuration and runtime behaviour are unchanged. The WebUI retains operational status and failover actions for existing deployments.
- Adding a backup through Ruru is not yet available. Ruru-led peer discovery, approval and initial sync remain needed before the simplified setup can replace the former manual workflow; connecting Ruru alone does not make a backup ready.
- Xcode's focused AdminWebCopy and Ruru settings suites passed (13 tests), and the admin page's inline JavaScript passed `node --check`. No live pairing, two-Mac test or visual review was performed.

### 2026-11-03 — Preserve each server's Ruru credential

- Credential sync now retains a backup's own Ruru token when its authority and service match the Primary's, and refuses a different configured authority before installing shared credentials. Legacy inheritance remains available when no Ruru connection is configured. Corrected the pairing guide: the old WebUI Join Code flow is no longer present.
- SwiftBot Debug build and six isolated `RuruWitnessSettingsTests` passed under Xcode. No live Ruru or two-Mac sync was exercised.
- Ruru-led peer discovery, explicit SwiftMesh credential approval, first-sync enrollment and real two-Mac failover validation remain unfinished. Pairing with Ruru alone does not make a backup ready.

### 2026-11-02 — Make Ruru the SwiftMesh entry point

- Moved role, network and transport controls under Advanced in the native settings and grouped WebUI mesh controls and diagnostics under Advanced; the WebUI leads with the Ruru connection.
- Existing role and sync mechanics are unchanged. Ruru-led peer discovery and working backup enrollment remain unfinished; a Ruru connection is not reported as a ready backup.


### 2026-11-02 — Simplify the SwiftMesh entry points

- Exposed Ruru setup during onboarding and in standalone SwiftMesh settings, and moved transport and return preferences under Advanced. Clarified that connecting Ruru does not itself enroll or synchronise a backup; removed references to the unavailable join-code flow from the WebUI.
- A complete Ruru-led backup enrollment, secure discovery and credential sync, browser setup, and real two-Mac validation remain open.


### 2026-10-27 — WebUI video playback crash

- [x] `_working-tree_`: Serialized HLS audio/video sample reads and reader cancellation on one queue. Task cancellation, idle expiry and segment-write failures now signal the pump instead of tearing down AVFoundation objects from another thread. Terminal guards reject late readiness/timer callbacks before accessing the reader/writer; completion waits for the last callback to return.
- [x] Added real A/V pump regressions for cancellation before callback registration, a stop request during a sample read, and deliberately replayed callbacks after teardown. Existing streaming, audio preservation and seek coverage is retained.
- Validation: Debug app build and all 25 focused `HLSPackagerTests` / `RecordingReliabilityTests` passed, including the three new regressions; `git diff --check` passed. Existing unrelated repository warnings remain. The screenshot identifies `copyNextSampleBuffer()` as the crash site, consistent with the removed race; the original gameplay recording has not been replayed. No release metadata changed.

### 2026-10-21 — Ordinary standby takeover through Ruru

- [x] Started, configured standbys with a Ruru identity and local preflight now
  share the existing serial five-second ownership retry loop. Readiness is
  checked before acquisition and again after a grant. Preference does not
  reserve the next lease; a non-preferred backup can take over after expiry.
  Stopped nodes, Workers and legacy nodes gain no automatic election path.
- [x] Added local takeover readiness to SwiftMesh and Overview, separately from
  transport health, reported operational status and output permission. Missing
  initial configuration, credentials/approval, damaged automation rules and
  unfinished imports are named blockers. A ready backup still waits for Ruru;
  normal standby waiting no longer appears as a failed Primary startup.
- [x] Protected configuration/credential installation across promotion and
  rechecked local state after the grant. A grant received during an unfinished
  import is returned before activation. Repeated connection setup preserves a
  valid same-identity lease; replies from replaced connections/stopped sessions
  cannot overwrite the current lease/deadline. Acquisition uses RuruClient's
  existing minimum-term API.
- Validation: Debug build and 183 selected Xcode tests passed, including owner
  crash with an outstanding monotonic grant, simultaneous ready backups,
  unavailable Ruru/recovery, blocked/unblocked readiness, Start/Stop, bounded
  retry refreshes, post-grant state changes, same-connection refresh and stale
  reply rejection. Tests use fake authorities/output callbacks, isolated stores,
  mock HTTP transport and loopback sockets. Offscreen light/dark checks covered
  ready and blocked states in SwiftMesh and Overview; the temporary renderer
  was removed afterwards.
- [ ] Automatic Preferred Primary return still needs its scheduling trigger:
  the checked coordinated handback protocol remains, but the trigger was removed
  with peer monitoring. A raw acquisition cannot displace a live owner. Settings
  now explicitly identify this as a saved return preference with inactive scheduling.
- [ ] Shared administration through the current owner and the richer standby
  node dashboard remain the next UI phase. A physical two-Mac/Ruru/Discord
  failover/return/partition drill, sleep/wake and target Intel validation remain
  unperformed. No deployment, commit, version or release metadata change.

### 2026-10-21 — Failover host-console controls, first pass

- [x] Standby Macs retain appearance, updates, local startup, local sign-in,
  cache clearing and companion-app pairing. Restrictions now apply to shared
  Discord credentials, OAuth/access policy and game-provider configuration
  rather than whole mixed settings pages. Full bot setup and the permission
  sheet's Kick & re-invite workflow remain guarded.
- [x] Discord's read-only token connection test is available on standby.
  Overview and Discord share lifecycle labels and explanations based on runtime
  ownership, standby services and recovery; promoted backups show Stop Bot.
  Shared Work Sharing policy follows runtime ownership rather than configured
  placement. Removed obsolete watch claims from Overview and its fixtures/tests:
  peer monitoring was deliberately removed in `655a60d` / `134d3a5`.
- [x] Restored the existing eligible Ruru recovery loop after settings apply
  and after demotion, including recovery following a Ruru restart. A handback
  refusal now retains its specific Ruru mismatch diagnostic rather than an
  earlier generic promotion refusal.
  Host bootstrap leaves running intent/output off until Start or autostart;
  settings/handler refresh after Stop cannot reacquire. Explicit Start with
  unchanged placement still obtains a grant, and late grants after Stop are
  returned before local ownership is published.
- [ ] Next: shared administration through the current owner and an authenticated
  standby node dashboard. Browser write guards, lease deadlines and fencing
  remain in place.
- [x] Ordinary-standby automatic acquisition is implemented in the subsequent
  takeover entry above. Physical deployment validation remains outstanding;
  Ruru does not push promotion instructions.
- Validation: Debug build and the final 159 selected Xcode tests passed with
  no exclusions, covering lease refusal/expiry, recovery after Ruru restart,
  preference/handback, stopped intent, late grants and local/shared replication.
  Updated obsolete tests to use an exclusive authority grant instead of removed
  peer-health election, and permit harmless refused acquisition attempts while
  still asserting release-before-successor ownership. Temporary offscreen
  light/dark rendering covered Discord, Integrations, Web Interface and Updates;
  the renderer was removed afterwards.
  Debug disables Sparkle, so real Release update/relaunch remains unverified.
  No live two-Mac/Ruru/Discord drill, deployment, version or release metadata change.

### 2026-10-21 — Apple Intelligence Shortcut bridges

- [x] Added three signed, bundled PCC workflows: `SwiftBot Gaming Patch
  Update`, `SwiftBot Software Update`, and `SwiftBot General Patch`. The native
  setup step guides the user through Apple’s three required one-time Add
  Shortcut confirmations and then authorizes all three for unattended use.
- [x] Each Shortcut owns its finished editorial style rather than receiving a
  generated prompt from SwiftBot. Gaming prioritises balance and gameplay;
  software prioritises drivers, compatibility, security, and upgrade impact;
  general patches prioritise user-visible changes, migrations, and known
  issues. All three include a SwiftBot-owned App Intent so Shortcuts can show
  the signed app's real icon. Their fallback tile uses lavender sparkles rather
  than an unrelated bird glyph.
- [x] Each workflow validates its input and Cloud response and returns a
  structured bridge error that activates SwiftBot’s fallback path rather than
  becoming a malformed summary.
- [x] Patchy now tries the bridge before direct Foundation Models and its
  deterministic fallback. Prompts retain a common compact Discord style while
  applying source-specific priorities for THE FINALS, games, drivers, Apple
  releases, and GitHub updates.
- [x] Direct Private Cloud Compute construction is entitlement-gated so an
  unsigned or unentitled build cannot abort before the fallback path runs.
- Validation: all three workflows passed the macOS 27 schema validator and
  signed successfully. Focused app tests and the Debug build were rerun after
  the three-profile routing and setup changes. No version, feed, or release
  metadata changed.

### 2026-10-18 — Grounded Apple Intelligence activity answers

- [x] Activity questions now resolve a Discord member locally, collect only
  that member's verified voice/Rewind facts, and bypass the model with a clear
  answer when the member cannot be matched or there is too little history to
  establish a pattern.
- [x] The Apple Intelligence WebUI test conversation now exposes the exact
  verified activity facts that informed an answer. Rewind game history remains
  scoped to time recorded in voice.
- Validation: focused `AIActivityFactsTests` and `AdminWebCopyTests` passed.
  Working-tree change; no commit or release created.

### 2026-10-17 — Runtime log feedback-loop cleanup

- [x] Public `/live` checks from the same host now remain diagnostic: repeated
  failures retain a registered Cloudflare tunnel instead of restarting it every
  three checks. Process death and actual path changes retain their existing
  restart handling.
- [x] Discord reconnect backoff now resets only after `READY` or `RESUMED`, not
  after an incomplete `HELLO`, and includes a small jitter to avoid synchronized
  reconnect bursts.
- [x] Apple Intelligence availability and display-name lookup are cached for
  the process lifetime, preventing repeated system-session attempts while
  settings or mesh configuration reloads report an unavailable model.
- Validation: Debug Xcode test run passed 14 focused gateway and AI-service
  tests, including unsuccessful-HELLO backoff and unavailable-model cache
  coverage. Same-host public-route behaviour still needs a live tunnel check.

### 2026-10-15 — Independent Ruru reachability flags

- [x] Reused the existing Ruru health check to flag unreachable/recovering Ruru
  on native Overview and the WebUI Overview. SwiftMesh shows the same operator
  guidance, and the backup-node status page receives optional credential-free
  display fields through `/live`.
- [x] Added one local Activity entry per observed outage/recovery transition.
  Reachability never grants or extends a lease. Guidance distinguishes a valid
  local lease from missing/expired permission; standby Discord output remains
  closed. No new probes, timers, notification destinations or dependencies.
- Validation: Debug app and test build succeeded; 57 focused Overview, witness
  health, mesh reliability and stop-role tests passed, including new outage,
  recovery, transition deduplication and optional public-payload coverage.
  Both modified WebUI pages' scripts parse; an isolated rendering check covered
  unreachable/valid-lease/recovering/legacy backup-status payloads.
- Existing validation limit: `ConsoleOverviewSnapshotTests/testCoordinatorSnapshotTracksWatchStartupAndStop`
  fails because the unchanged `ClusterCoordinator.currentSnapshot()` sets
  `isFailoverWatchActive` to false unconditionally. It failed in two runs and
  was excluded from the final focused run; no takeover/watch logic was changed
  to mask it. Physical multi-Mac outage/recovery remains an operator test.
- Working-tree change; no commit or release created.

### 2026-10-13 — Phase 1–3 monitoring and pairing completion

- [x] A newly paired Failover now inherits a valid Ruru endpoint, service ID,
  and bearer token through SwiftMesh’s existing sealed,
  credential-authorized response. It saves the connection in Keychain and
  reinstalls its lease hooks only after its credential/snapshot sync succeeds.
  Older Primaries omit the optional field; legacy existing pairs remain
  unchanged until re-paired.
- [x] The new-deployment guard now offers **Set Up Ruru…** directly from its
  explanatory alert instead of leaving the user at a blocked role picker.
- Validation: focused Keychain-isolated inheritance and wire-compatibility
  tests passed locally. A physical two-Mac pairing, Ruru operator approval,
  WAN reachability, and standby promotion remain required before claiming this
  flow is deployed.

### 2026-10-13 — Phase 3: require Ruru for new SwiftMesh setup

- [x] The native role picker and WebUI configuration patch now reject a new
  Standalone → Primary/Fail Over transition until a valid independent Ruru
  connection is in Keychain. The UI explains the next action in the existing
  Ruru settings section.
- [x] Existing non-standalone, peer-only deployments remain `legacyPeer` and
  can continue changing roles while they are migrated. The reliability guide
  documents the safe Ruru-first migration and fresh Join Code rollout.
- Validation: transition coverage confirms new setup is guarded while legacy
  compatibility is preserved. Lease, replication, output gating and existing
  pairing wire compatibility are unchanged.

### 2026-10-13 — Phase 2: SwiftBot operational readiness reports

- [x] SwiftBot now feature-detects Ruru's `operationalStatus` capability and
  reports typed, bounded configuration, credential, snapshot, peer-sync, and
  Discord readiness every presence interval. The native SwiftMesh diagnostic
  grid shows the last local readiness state.
- [x] Peer disconnection/stale standby sync reports as degraded, independently
  of Ruru reachability. Reporting is strictly observational: it cannot acquire,
  renew, release, or alter a lease, Discord output gate, promotion, or failover.
- Validation: focused witness-client coverage asserts the typed request has no
  lease route and readiness mapping coverage exercises sync/credential states.

### 2026-10-13 — Phase 0: Ruru-guarded SwiftMesh policy

- [x] Defined the derived deployment states: standalone, `ruruGuarded`, and
  `legacyPeer`. The state is not persisted, so existing peer-only pairs retain
  their current configuration until they are deliberately migrated.
- [x] Documented that Ruru is required for new SwiftMesh setup and that the
  legacy path lacks partition-safe exclusive ownership. New Ruru SwiftBot
  services use a five-minute template lease; existing services are unchanged.
- Validation: focused model coverage added. No lease, failover, transport, UI,
  or pairing behaviour changed in this baseline phase.

### 2026-10-12 — Graceful system session-end handoff to Ruru

- [x] `_working-tree_`: SwiftBot observes macOS's workspace notification for
  logout/power-off. On app termination it sends Ruru an ephemeral session-ending
  presence snapshot, freezes and drains local work, saves state, then uses the
  existing lease release handler. If drain or save fails, it stops renewal but
  leaves the lease to expire under its normal deadline.
- Ruru shows the notice only while participant presence is fresh. The notice
  does not grant, release or transfer ownership. Ordinary app quit also drains
  and releases cleanly, without marking a system session-ending event.
- Validation: SwiftBot and Ruru Debug builds passed, and `git diff --check` is
  clean. Tests were not rerun after this lifecycle extension; no live logout or
  power-off was exercised.

### 2026-10-12 — Local RuruClient dependency

- [x] `_working-tree_`: Added Ruru's application-neutral `RuruClient` SwiftPM
  product as a local sibling dependency (`../ruru`). SwiftBot now resolves and
  links the package without changing its existing `MeshWitnessClient`, lease
  loop, pairing flow, persistence or failover behaviour.
- The local path is intentional until RuruClient receives its first published
  semantic-version tag; a dedicated follow-up will replace the internal HTTP
  client while retaining SwiftBot-specific orchestration.
- Validation: XcodeGen, `git diff --check` and the SwiftBot Debug build passed.

### 2026-10-11 — SwiftMesh Status operational overview

- [x] `_working-tree_`: Reworked SwiftMesh Status around the live cluster map, a compact Primary/Ruru/Failover/Workers health group, real session activity, work-sharing state and collapsed diagnostics. The summary now reports actual failover availability and uses “Running” rather than pairing language when no peer is connected. Existing status polling, topology, node controls, handover controls, lease behaviour and Settings pairing flows are unchanged. Debug build and the full Debug test suite passed; live multi-Mac/Ruru validation remains unperformed.

### 2026-10-11 — SwiftMesh Settings refinement

- [x] `_working-tree_`: Reorganised native SwiftMesh Settings into This Mac, Paired Nodes, Pairing, Failover, Ruru and Work Sharing. Paired Nodes now lists only Macs that actually report to the mesh, using their live hardware/icon data through the credential node ID; unused Join Code approvals live separately under Pairing Approvals and use a key icon. Secrets and node diagnostics use focused sheets, and Ruru distinguishes configuration, reachability and the local lease without inferring protection from a hostname. Status retains runtime diagnostics; Settings no longer presents Leader Term or a local listener as cluster health. Debug build and focused cluster/Ruru tests passed; no failover, lease, replication, credential-storage or worker scheduling behaviour changed.

### 2026-10-10 — GitHub release description cleanup

- [x] `_working-tree_` (log only; release edits applied directly on GitHub): Rewrote all 34 published SwiftBot release descriptions (1.3–1.27.3) in SwiftMiner's readable Markdown style with plain-language introductions, emoji section headings, and focused bullets. Recovered sparse entries from archived notes and release commits; re-fetched every release to verify the exact body and unchanged tags, titles, dates, status, and assets. GitHub Markdown rendering checks passed for three representative releases. App settings, builds, Sparkle feeds, and HTML release-note archives were not changed.

### 2026-10-10 — Persistent recording comments

- [x] Refined the comments layout: existing comments come first, with the composer below a subtle divider. Post/Refresh buttons use compact 32px controls in both the watch page and member player; light/dark and desktop/mobile layouts checked.
- [x] `_working-tree_`: Added plain-text comments with author/time below the watch player and in member clip playback. Signed-in admins and eligible members can post; viewers remain read-only. The server supplies author identity, checks CSRF/clip access/active ownership and reports persistence failures visibly. Comment IDs deduplicate retries; failed posts retain the draft and playback remains in place.
- [x] Comments are atomically saved to `recording-comments.json`, survive reload/restart and travel through the existing validated SwiftMesh snapshot. Local/shared clip identities remain distinct. Existing history is preserved on corruption, write failure or capacity limits; Activity records comment/author IDs without the text. This is an append-only basic log, without editing, deletion or replies.
- [x] Debug build and 78 focused comments/auth/recording/coordination/snapshot tests passed. Browser checks passed posting, disk-backed preview reload, escaped multiline text, error drafts, viewer/member UI and eight widths; native HLS/hls.js seeking to 3:00 still passes. Light/dark layouts inspected and the sample preview refreshed. Live multi-Mac deployment remains unvalidated; no release metadata changed.

### 2026-10-10 — Events sidebar icon

- [x] `_working-tree_`: Corrected the Events calendar glyph to white inside the coloured Web UI sidebar tile. Verified the rendered SVG in light and dark themes, inspected the preview and passed the Debug Xcode build.

### 2026-10-10 — Apple-native encoded seeking

- [x] `_working-tree_`: Uncached watch seeks now request HLS from the selected timestamp through the existing local/shared routes. RecordingsKit uses AVAssetReader.timeRange, rebased Core Media sample timing and the existing required VideoToolbox H.264/AAC encoder; no FFmpeg runtime, package or new application layer was added. Source revision, quality and starting position pin each cache and rendition URL.
- [x] The player keeps the full AVFoundation-measured duration, adjusts controls/skip shortcuts/playback reports for the stream offset, retains play/pause changes during preparation, coalesces dragging, cancels stale browser requests and retries busy encoders before replacing the stream. Initial masters prepare only the low rendition. At most two encoders run; a seek can supersede this recording's oldest active encode, preserving valid published chunks and continuing viewers from an interrupted prefix's endpoint. Downloads continue to transfer the complete original independently.
- [x] Debug Xcode build and 82 focused recording/HLS/coordination/auth tests passed. Native checks verify requested footage, tail-only duration, rebased audio/video, busy-slot seeking, cache reuse, invalid/revision-mismatched offsets, AVFoundation duration metadata and authenticated peer routing. Browser checks pass native HLS and growing hls.js playback, uncached paused/playing seeks, busy retries, reverse seeks, rapid dragging, Play during preparation, interrupted-prefix continuation, complete downloads and the existing responsive watch regressions. The standalone preview now has a 3½-minute synthetic clip; jumping to 3:00 passed both native HLS and hls.js checks. An additional native stress check retained a playable four-second A/V prefix when seeking to 180 seconds with both encoder slots occupied. Live gameplay and deployed Mac-to-Mac performance remain unvalidated. Existing unrelated repository warnings remain; no release metadata or publication changed.

### 2026-10-10 — Full recording timeline and original downloads

- [x] `_working-tree_`: The watch scrubber now reads the original's full duration instead of ending at the encoded HLS portion. Seeking beyond available HLS switches to the original at the requested timestamp while retaining play/pause; metadata probes are released on navigation. This initial fallback has been superseded by Apple-native encoded seeking above.
- [x] Added an authenticated original download endpoint that streams every byte using sequential reads capped at 8 MiB, supports range resume and HEAD, preserves the owner's filename, and rejects changes in source size/revision during transfer. Both HTTP writers support incremental bodies; shared downloads reuse approved HMAC owner reads and member permissions.
- [x] Debug Xcode build/test passed all 67 selected recording/coordination/auth tests, including byte-for-byte 20 MiB downloads through actual Network and NIO loopback sockets, range resume, source replacement and shared multi-chunk transfers. Browser checks passed native HLS partial timelines, growing hls.js EVENT timelines, uncached seeks while paused/playing, and original downloads before encoding completes; existing watch/HLS regressions and eight widths passed. The standalone preview is refreshed. No dependencies, release metadata or publication changed.

### 2026-10-10 — Recording playback controls

- [x] `_working-tree_`: Added an always-visible watch control bar with a draggable seek timeline, buffered/played indication, elapsed time, play/pause, 10-second skips, mute/volume and fullscreen. Seeking preserves play/pause, stays inside published seekable ranges, and follows growing HLS playlists. Video-focused Space/K, arrows, J/L, Home/End, M and F shortcuts complement accessible sliders/buttons; fullscreen retains controls and navigation releases listeners. Native controls remain the unenhanced fallback.
- [x] Debug Xcode build and browser checks passed real native HLS dragging while paused/playing, keyboard/skip/volume/fullscreen controls, hls.js seeking, partial EVENT playlist bounds, navigation cleanup, original fallback and eight responsive widths. Refreshed the standalone sample preview; first-view seeking remains limited to already encoded content. No dependencies or release metadata changed.

### 2026-10-10 — Progressive Mac-encoded recording streams

- [x] `_working-tree_`: Owners now encode H.264/AAC directly into incremental HLS chunks with required VideoToolbox hardware, using the existing RecordingsKit packager and bundled hls.js. Native HLS is preferred where supported; playback adapts between 720p/3 Mbps and 1080p/8 Mbps ceilings, retains source cadence, and falls back to original playback on failure. Downloads retain originals. Library listing no longer queues whole-file background encodes.
- [x] Added authenticated shared HLS reads with existing member permissions, sharing opt-in, trusted owner routing, and redirect rejection. Only the viewer's server attaches playback grants; manifests reject foreign URLs and rendition URLs pin a source revision. Identical viewers share an encode; at most two HLS encoders run, idle work stops after 90 seconds, disk-write failures propagate, and per-rendition output is capped at 5 GiB alongside existing cache trimming.
- [x] Debug Xcode tests passed: 94 selected recording, HLS/transcode, cluster-security, and web-authentication tests. Native sample chunks were ready in about 0.5s before complete export; browser checks passed native HLS, bundled-player playback/seek, fallback, stale setup cancellation, navigation cleanup, and eight responsive widths. First-view seeking currently covers encoded content until completion; shared bytes still use the main server relay. Live multi-Mac streaming remains to be validated; no release metadata changed or publication performed.

### 2026-10-10 — Recordings watch page refinement

- [x] `_working-tree_`: Added a responsive 70/30 watch layout with compact same-game-first recommendations from the existing library API, retained native playback/streaming and participant chips, and added original-file download plus expandable/copyable filenames. Visible suggestions read real durations with two concurrent metadata probes and a bounded cache; navigation cancels requests and preserves selected clips across library filters/pages. Fix Match refreshes off-page recordings in place. No dependencies or release metadata changed.
- [x] Debug Xcode build and 15 recording reliability/coordination tests passed. Browser fixture checks covered playback/seeking, progress events, volume/fullscreen, download/copy, recommendation navigation, Fix Match without replacing the player, missing thumbnails/metadata, offline/empty/error states, stale responses, and eight widths (320–1600px); light/dark/mobile layouts inspected. Existing unrelated lint/build warnings remain; live shared-node streaming was not exercised.
- [x] Aligned the reference layout with a compact artwork/actions row, translucent metadata inset, grouped recommendations, and an accessible central Play button that preserves native controls. Recommendation search filters the full visible library before pagination without replacing the player or changing library filters. All 16 recording tests and browser checks for search, keyboard playback, and eight responsive widths passed; refreshed the standalone sample preview.
- [x] Replaced the watch page's file path and copy control with “Located on [server name]” from the recording's node name. Refreshed the preview with John Studio sample data; Debug build, JavaScript parsing, and browser checks across eight widths passed.

### 2026-10-10 — 2.0 release notes

- [x] `_working-tree_`: Drafted `docs/release-notes/2.0.html` from changes since 1.27.3, covering the native console and Web Interface transition, automation and moderation expansion, SwiftMesh/Ruru recovery, shared recordings, Lookup, Rewind, and music cards. Included 1.x migration guidance; release copy only, with version/build settings and the ShipHook-owned feed unchanged.
- [x] Debug Xcode build, HTML structure and diff checks passed. Verified built Info.plist version/build and Sparkle URL/key against project settings and `docs/appcast.xml` (1.27.3 / 2026100422). Existing lint/build warnings remain. The browser rejected the local-file preview, so visual rendering was not checked; nothing published.
- [x] `_working-tree_`: Expanded the notes to present 2.0 as SwiftBot’s largest release, with dedicated sections for the console, full Web Interface, automation engine, Events, moderation, SwiftMesh recovery, Ruru, shared recordings, Lookup, Rewind, credential security, fixes, and migration. Distinguished existing dashboard capabilities from newly added behaviour; versioning and publication remain out of scope.

### 2026-10-09 — Report this Mac's Web UI to Ruru

- [x] `192827d`: Participant presence reports now carry this Mac's
  optional HTTPS website origin so Ruru can link to the new owner's Web UI in
  failover/recovery alerts. Invalid URLs, credentials, queries and fragments
  are omitted; disabling the local Web UI withdraws the address. This uses the
  existing bounded reporting loop and does not acquire/renew ownership or depend
  on recording sharing. Earlier Ruru versions ignore the optional field.
- [x] Build and 22 MeshReliabilityTests passed, including a named standby's
  website report and invalid/credential-bearing URL omission. The final build
  and 22-test rerun also passed; existing unrelated lint warnings remain. No deployment
  or live two-Mac/Ruru/Discord failover drill was performed.

### 2026-10-08 — Report standby presence to Ruru

- [x] `_working-tree_`: SwiftBot reports its stable node ID, display name and
  runtime role to Ruru every monitoring cycle (15-second interval), including
  Standby and Worker nodes. Authenticated `participantPresence` v1 discovery is
  cached for one minute and reset on configuration changes. Reports neither
  acquire nor renew leases, and failures do not alter ownership deadlines or
  output permission. Older Ruru versions remain compatible.
- [x] Tests cover a named standby report without acquisition, unsupported
  discovery, rejected reports and preservation of an existing lease deadline.
  Selected mesh/Ruru settings tests passed (36 tests); the final isolated build
  and all 21 MeshReliabilityTests passed. Intermediate shared-folder runs hit
  simultaneous console changes/stale test linkage and a build-directory lock;
  the isolated check includes the latest sources. Deployment to the real pair of
  Macs is unverified.

### 2026-10-08 — Automatic WebUI backup and Ruru setup

- [x] `_working-tree_`: **Pair SwiftBot → Continue in SwiftBot → Set Up Backup**
  now completes configuration, credential enrollment, inherited Ruru setup,
  authenticated service verification and first bot sync in one flow. Fresh and
  existing installations share the same runtime routine; copied codes remain a
  fallback. Progress and retry replace success based only on a ping. Local review
  preserves the recording-sharing choice and requires no second Ruru code or
  operator approval for bot failover.
- [x] Pairing closes previous output before replacing identity, preserves terms
  and the local listener port, installs ownership handlers before runtime starts,
  and keeps automatic takeover disabled until promotion readiness succeeds.
  Primary health detects stale invitations missing its Ruru authority. Ordered,
  awaited persistence bypasses settings throttling and suppresses competing
  runtime saves during setup. Ready backups persist auto-start and keep Discord
  disconnected until promotion. WebUI/tunnel and optional recordings setup stay
  local; recording website approval remains separate.
- [x] Debug build, 109 focused tests and WebUI script syntax checks passed.
  Added read-only Ruru authentication/capability tests, inherited-setting and
  monotonic-term tests, and local HTTP integration tests for first sync,
  missing credential approval and mismatched Ruru invitations. Existing lint and
  unrelated compiler warnings remain. Checked the WebUI dialog and native
  review/ready layouts in isolated previews; no live two-Mac/Ruru/Discord drill,
  production settings changes, version bump or deployment.

### 2026-10-08 — Local launch signing repair

- [x] `_working-tree_`: Fixed the supplied DYLD launch failure: the installed
  ad-hoc app enabled hardened runtime but had no Apple Team ID, so library
  validation rejected its embedded RecordingsKit. Disabled hardened runtime
  for Debug through XcodeGen's `settings.configs.Debug` and made the local
  signing post-action explicitly clear signature flags while retaining
  entitlements and its stable designated requirement. Release keeps hardened
  runtime and the Debug script remains a no-op for Release.
- [x] XcodeGen, Debug build and two hosted KeychainIsolation tests passed.
  A native framework fixture reproduced the crash before signing repair,
  launched afterward, and confirmed the Release no-op. The installed app was
  backed up, stripped only of signing-blocking Finder/resource-fork metadata,
  and repaired with the existing local development identity. Both installed
  and rebuilt apps passed strict recursive signature verification and survived
  isolated eight-second launch checks without loading live bot configuration.
  Existing source/lint warnings remain. Verified built Info.plist version/build
  and Sparkle URL/key; local and live feeds still match 1.27.3 / 2026100422.
  No release preparation, version bump, publication or source commit.

### 2026-10-07 — Simple standby WebUI

- [x] Managed nodes now serve a separate status homepage at `/` and
  `/index.html`, including HEAD probes and anonymous/admin/member visits. It
  shows role, bot-control and Discord connection status plus recording guidance,
  with no admin sidebar or locked feature tabs. Page selection uses the same
  runtime access guard as browser writes, so saved Standby nodes regain the full
  WebUI on takeover and saved Primary nodes lose it when ownership is lost.
- [x] A small same-origin, no-credential `/live` JSON probe checks every ten
  seconds in visible tabs and refreshes across role changes, preserving the
  bookmarked page and existing session. Missing legacy flags leave the page
  alone; failed probes show unavailable status. Only the runtime access flag is
  added to public liveness. The HTTP listener, mesh and authenticated recording
  routes stay independent; lease/output guards, credentials and mutations keep
  their existing authorization. Removed the old locked-tab renderer.
- [x] XcodeGen and Debug build passed. 89 focused tests passed, including two
  new HTTP tests for visitor roles, GET/HEAD, CSP/nonces, public probe data,
  takeover/demotion, denied edits and retained media forwarding, plus existing
  recording coordination, authentication and pairing suites. After the final UI
  cleanup, the nine homepage/WebUI copy tests also passed. Final WebUI scripts
  parse and diff checks pass. Checked standby appearance and automatic dashboard
  restoration to a bookmark, then demotion with an admin dialog open, using the
  isolated AdminPreview server. Preview retained in the sibling Ruru checkout
  under `.artifacts/standby-webui`. No live multi-Mac takeover, actual tunnels,
  Discord, deployment or production credentials/settings changes.

### 2026-10-07 — WebUI-first SwiftMesh pairing

- [x] Made **Web Interface → SwiftMesh → Pair SwiftBot** the main joining path.
  Its redesigned dialog offers a local recordings choice and **Continue in
  SwiftBot**. Copy Join Code sits under the fallback disclosure and retains that
  choice. The optional `recordings=1|0` URL hint preselects the native review;
  it cannot enable sharing without local confirmation. Legacy and ambiguous
  hints keep the local default. Existing pairing authentication and lease
  contracts are unchanged.
- [x] Rebuilt native Join confirmation with compact connection cards, a clear
  sharing switch, this Mac's website, and a paired/Open Recordings state. First
  launch carries the same WebUI choice. Copy names the Ruru operator's one-time
  website approval and the remaining website/folder setup when needed.
- [x] XcodeGen, latest Debug build, inline JavaScript syntax and diff checks
  passed. 87 focused tests passed with zero failures, including two new WebUI
  handoff/default tests, recording coordination, pairing, self-join and WebUI
  authentication/copy. Checked the actual native dialog in dark/light appearance,
  its sharing switch and paired state, first-launch review, and the WebUI dialog
  plus copy/cancel behavior in isolated fixtures. Screenshots are retained in
  the sibling Ruru checkout under `.artifacts/max-pairing`. No live John/Max
  pairing, real Discord sign-in or website approval was exercised; nothing
  deployed and no production credentials or settings changed.

### 2026-10-07 — Max-side recording pairing preview

- [x] Added a Debug-only `recording-pairing` scenario to the existing isolated
  screenshot mode. It shows the actual native Join confirmation with synthetic
  John/Max websites and Ruru connection details. Join changes only visible fixture
  state; it never applies a code, saves credentials or contacts a server.
- [x] XcodeGen and Debug build passed. Checked the sharing toggle, own website
  guidance and paired/Done state in a temporary separately identified app bundle;
  screenshots retained for review. Real settings/Keychain/services remain isolated
  by the existing screenshot mode. No production UI flow changed, no additional
  tests were needed, and first-launch onboarding/live pairing were not exercised.

### 2026-10-07 — Recording sharing as part of SwiftMesh pairing

- [x] Join confirmation and the first-launch Paired screen offer **Share this
  Mac's recordings**, including automatic deep-link pairing. It remains a local
  opt-in; pairing succeeds without sharing. A successful pair immediately installs
  its stable enrollment identity and inherited Keychain-backed Ruru connection
  for recording discovery without changing lease ownership handlers.
- [x] The recording directory client proposes this Mac's configured HTTPS website
  through Ruru's generic origin enrollment route. Ruru shows it for exact-origin
  approval, persists the policy and enables reporting. SwiftBot publishes only
  after capability discovery confirms its allowed origin, while pending/declined
  status explains the next step. Revoked routes clear before enrollment awaits;
  opt-out withdraws pending requests and library reports. Older Ruru retains
  manual setup compatibility. No tunnels/DNS, primary website copying, bot
  credentials or lease requests are part of recording enrollment.
- [x] Explicit sharing persistence now has its own checkpoint operation. Delayed
  generic settings snapshots preserve the current persisted choice, preventing
  both accidental re-enabling and loss of a new opt-in. Setup and architectural
  guidance updated; media still flows owning SwiftBot → website SwiftBot → viewer
  and never through Ruru.
- [x] XcodeGen and the Debug Xcode build/test invocation passed 101 focused tests,
  zero failures: 12 recording coordination, three recording reliability, pairing,
  cluster settings, Keychain isolation, public media authentication, failover and
  self-join checks. New coverage exercises pending/approval/rejection, old Ruru,
  revoked routing, real Join import with synthetic isolated credentials, and
  stale settings snapshots. Ruru passed its full 97-test suite and its native
  approval UI was checked in an isolated preview. SwiftBot pairing UI visuals,
  live John/Max connectivity, real Discord and mixed deployed builds were not
  exercised. No real Keychain, deployment, signing or version changes.

### 2026-10-07 — Combined recording libraries through Ruru

- [x] Added local opt-in under native Recordings → Shared Library. A dedicated
  client reports one library endpoint per Mac through Ruru's existing generic
  catalogue and discovers service-scoped, allowed HTTPS origins. Reporting runs
  every 25–35 seconds independently of lease renewal and Discord/failover tasks.
  Monotonic freshness, complete revision-checked paging, bounded remembered
  libraries, withdrawals and explicit revocation prevent retained metadata from
  becoming playback authority. Rich peer lists remain on SwiftBot.
- [x] Recordings combines local/remote libraries regardless of saved or runtime
  bot role. Public and mesh routes admit only HMAC-authenticated, opted-in media
  reads, including on Fail Over; exports/mutations do not inherit that permission.
  Stable node IDs replace names/browser-supplied destinations. Peer responses
  cannot choose authenticated URLs; recording sessions refuse redirects and HTTP
  fallback. Existing member clip permissions also apply to media access tokens.
- [x] Missing folders and stale remote lists retain clips marked unavailable.
  Browser cards disable starting them and show status. Legacy local links,
  settings and named game/source preferences remain compatible. Moving files,
  replication, remote HLS/exports and direct browser-to-owner grants remain
  future work. Playback is owning SwiftBot → website SwiftBot → viewer;
  Ruru sees neither recording lists nor media bytes. Setup and limits are in
  `RECORDING_COORDINATION.md`; architecture and agent context updated.
- [x] XcodeGen and the Debug Xcode build/test invocation passed 101 focused
  tests with zero failures: nine new coordination tests, recording reliability,
  WebUI authentication/copy, mesh failover/preference/security, clip people and
  storage isolation. A 201-clip fixture proves complete aggregation with shared
  display names and playback while Max remains Standby; outage, revocation,
  restart, paging conflict, tampered destinations and range preservation are
  exercised. Real loopback redirects verify that bearer and mesh authentication
  never follow another origin. Inline admin JavaScript parses and diff checks
  pass. Existing unrelated repository warnings remain. Native/WebUI visuals,
  live John/Max playback through their tunnels and a complete SwiftBot suite were
  not checked. Nothing deployed; versions, credentials and DNS remain unchanged.

### 2026-10-07 — 2.0 code review (`d8b6334` plus working tree)

- [x] Recorded six release-readiness findings in `Documentation/CODE_REVIEW_2_0.md`: Gateway blocking by delayed rules, live moderation precedence, viewer webhook disclosure, webhook secret persistence, unwired reaction/slash triggers, and incomplete scheduled-edit cancellation. Debug and unsigned Release builds and all 857 Xcode tests passed; findings remain open. Created `2.0-prep` at the user's request, preserving all uncommitted changes. Review only, with no implementation or version changes.

### 2026-10-07 — Automation conditions, memory, schedules and Events (_working-tree_)

- [x] Added nested AND/OR/NOT condition groups and balanced If/Otherwise/End If steps, with ordered editing, expiring named counters, user/channel/server/rule scopes, and persisted cooldowns. Saved branch choices and counter effects survive delayed recovery; simulation uses a separate copy of memory. Rules can stop on failure or continue and report it. Recent runs expose step traces, errors, waits and uncertain effect outcomes.
- [x] Added one-time, daily, weekly and interval triggers, using calendar time zones for daily/weekly recurrence. New admin-only **Events** WebUI page loads Discord Scheduled Events across connected servers and creates rich embeds at event start, before/after start, or a custom date/time. Announcements are one-off, with a trash button to remove them and no enable toggle; start-relative timing follows event edits before admission, and moving an already admitted event does not repeat the announcement. Scheduled effects check current rule enablement/steps/trigger and Discord event state before sending. Cancelled, removed, changed or unverifiable events stop with a diagnostic. Only the output owner executes; the latest occurrence catches up within five minutes, with older missed occurrences skipped. Memory and cursors use the existing SwiftMesh snapshot transaction.
- [x] Debug Xcode build and 125 focused tests passed: automation recovery/conditions/counters/schedules, moderation precedence, AI transforms, template compatibility, Discord REST, WebUI auth/copy, storage isolation, mesh reliability and output guards. Includes tests for all three event timing modes, duplicate prevention, cooldown restart, saved branch decisions, failure policy, corrupted memory, recurring schedules, DST and event/rule cancellation. Admin scripts parse; checked the Events form, timing controls, embed preview and save/reopen in local AdminPreview. Service/model lint has no new violations; the build still reports existing unrelated repository warnings. Live Discord sends and a two-Mac event failover were not exercised. After the one-off adjustment, the 23 recovery/WebUI copy tests also passed, including the rescheduled-event deduplication check; verified trash removal in the local preview. No publishing or version changes.

### 2026-10-06 — Moderation enforcement and WebUI

- [x] `_working-tree_` — Added ban (optional 0–7-day message cleanup, default preserves history) and explicit remove-timeout rule actions through the guarded Discord service, automation journal, and dry-run simulator. Kick/ban reasons render variables and use Discord's encoded audit-log header. Invalid timeout/cleanup durations fail before Discord requests. Ban templates start disabled, and enabling/saving a ban rule requires a WebUI confirmation.
- [x] Moderation shows enforcement counts, searchable rules with enabled/disabled filters, specific action summaries, a template disclosure, and the latest 20 saved moderation audit events. Failed moderation runs are audited; the moderation snapshot is admin-only. The page refreshes every 15 seconds while visible and retains search/filter selections. Save/toggle/refresh errors are surfaced. Added representative preview fixtures; architecture reference updated.
- [x] Debug Xcode build and 91 focused Xcode tests passed (DiscordGuildRESTClient, DiscordServiceDM, AutomationModerationPrecedence, AutomationTemplateCatalog, AutomationRecovery, AdminWebServerAuth, AdminWebCopy). Inline JavaScript syntax, preview fixture checks, and `git diff --check` passed. Browser checks covered search, rule-state filters, ban/remove-timeout controls, and sample audit activity. Existing repository warnings remain; no warnings reported on added lines. Live Discord enforcement was not exercised. Changes are uncommitted; version/release metadata unchanged.

### 2026-10-06 — Ruru Preferred Primary

- [x] SwiftBot reads Ruru's Preferred Primary (`POST /v1/service/policy`, v1) with the service token every 5 s, with a 5 s timeout. `MeshPrimaryPolicy` validates strictly: version 1, matching cluster, an explicit null or a valid 1–128-byte ID, and a non-negative integer revision. 404 counts as legacy, and anything else as unavailable. `MeshPrimaryPreferenceTracker` drops results from older generations, older revisions, and contradictory equal revisions. It clears on stop and on any witness configuration change. The token is never logged.
- [x] With a fresh preference naming a node, only that Standby's reclaim timer runs (`MeshPrimaryPreferenceDecision`), through the existing coordinated handback. A null preference, no witness, or a 404 keeps the configured-Primary rule. Stale or unavailable reads, and a Ruru that isn't ready (quarantine), start nothing. Handback transfers carry an optional `targetNodeID`, proven by an enrollment-key signature, and an `automatic` flag. Owners refuse automatic transfers that are unverified or not preferred, and re-check before commit. A change mid-transfer aborts and the owner resumes immediately, while recorded commits still replay. Failover, Manual Promote, output gating, lease deadlines, term fencing and quarantine are unchanged. Workers are never promoted by the preference.
- [x] Recovery and Pairing shows **Current Owner**, **Preferred Primary** (checking, none, unavailable with last value, or not supported) and **This Mac's node ID**. Auto-Reclaim shows on a Fail Over when Ruru is configured, with a footer explaining which Mac reclaims. The WebUI Ownership group adds Current Owner and Preferred Primary as display-only payload fields.
- [x] 22 new tests: policy decoding, the client against a stubbed URLSession (request shape, 404, 4xx/5xx, offline), the tracker, the decision rules, and stop clearing. Seven two-coordinator loopback tests use a fake authority that refuses a second owner. They cover a preferred return with release-before-acquire and a higher term, a non-preferred or configured-Primary reclaim refused locally and by the owner, unverified identity refused, a change mid-transfer aborting and resuming, quarantine or unavailable intent starting nothing, failover with the preferred node offline, and a selected Worker never promoted. A mutation check confirmed that disabling the owner gate fails the identity and non-preferred tests. Full suite: 830 tests, with one pre-existing unrelated failure (`ThirdPartyNoticesTests.testApacheLicenceTextIsIncludedInFull`: the notices list SwiftNIO mid-line). Not checked: two real Macs against a deployed Ruru, a Ruru policy edit during a live lease, the native UI visually, and mixed-build pairs. Uncommitted; nothing published; versions and signing unchanged.

### 2026-10-06 — Ruru in SwiftMesh setup, visible WebUI errors, Pair SwiftBot

- [x] **WebUI errors were invisible everywhere.** `setMessage()` wrote into `#message` inside the `display:none` `#overviewHiddenPlumbing`. All 66 callers, including the SwiftMesh pairing refusals ("sign in again", "use https", "only on the active Primary"), showed nothing, so **Pair this Mac** looked dead. `#message` is now a fixed toast above dialogs (`role=status`, or `alert` for errors), auto-hiding after 5 s, or 10 s for errors; clicking dismisses it. Pairing errors now use `requestErrorText`, so the server's own reason shows.
- [x] Renamed the button to **Pair SwiftBot**, with clearer copy. The dialog says when the Join Code also carries Ruru. A Primary now refuses a Join Code it generated itself, which would have made it a Fail Over of itself, and its settings stay unchanged.
- [x] Ruru is part of SwiftMesh setup. `/api/swiftmesh` has an optional `witness {host, health, leaseHeld}`, display state only, with no token, cluster ID or path. The WebUI Cluster map shows a Ruru card above the Primary, with a solid line while this Mac holds the lease. A new Ownership group shows Ruru's status, or "Not set up" with an explanation. The standalone setup page mentions Ruru as optional. Setup stays Mac-only under the web secrets policy. The native Join confirmation sheet and the onboarding "Paired!" screen show which Ruru the Fail Over inherits.
- [x] 93 tests passed: PrimaryStopRole, the new SwiftMeshSelfJoin, AdminWebServerAuth, AdminWebCopy, RuruPairingCode, MeshWitnessHealth, MeshReliability and KeychainIsolation. The inline admin JS passes `node --check`. Checked in AdminPreview, which now has a witness fixture and a `/api/swiftmesh/pair` refusal, or a link with `PAIR_OK=1`: the map card, the Ownership group, and the pairing toast. Not checked: a live pair between two Macs with a Discord sign-in. On DevMini, 12 SwiftBot builds, including stale `Documents - DevMini/.../build` copies, are registered for `swiftmesh://`, so the link may open an old build there.

### 2026-10-06 — Stopped Primary shown as Failover

- [x] Fixed a 2.0 regression from `658c797`. Stopping a Primary, or signing out, locked every settings page with "managed by the Primary node". `ClusterCoordinator.stopAll()` runs the demotion handler to close output, and `meshDidDemote()` set `lastPublishedRole = .standby`. Nothing reset it, because no snapshot is published after stopAll. With a witness, the released lease's `meshOwnershipDeadline` also expired about 30 seconds later and locked the console independently. The new `meshDidStop()` restores the runtime role from the coordinator snapshot and clears the released deadline. Output is already closed, and Start acquires ownership again before enabling it. Demotion, lease expiry while running, and output gating are unchanged.
- [x] `PrimaryStopRoleTests` reproduced both failures before the fix. The suite also checks that an expired lease on a running Primary still locks. With MeshReliability, MeshFailoverIntegration, AppOutputGuard, RuruPairingCode, MeshWitnessHealth and KeychainIsolation, 48 tests passed. Live check on DevMini: Ruru at `witness.swiftbot.dev` is ready and accepts DevMini's cluster ID and token. Plain Python requests get Cloudflare error 1010 there, but SwiftBot's CFNetwork User-Agent passes. Not reproduced in the running app. A Primary whose Ruru acquire fails at Start still correctly starts as Failover.

### 2026-10-06 — Ruru alignment and Cluster Map witness

- [x] Reviewed `~/Documents/GitHub/ruru` against SwiftBot. The lease wire protocol already matched: routes, bearer auth, the `clusterID/nodeID/term/nodeName` body, 30-second grants, 409/401/403 handling, and 256-byte names. Fixed the pairing decoder to match Ruru's server. Cluster IDs are now 128 UTF-8 bytes and may contain inner spaces. Tokens are now 32–512 bytes, not 1024. The decoder also accepts Ruru's current **Copy** output (bare `{endpoint,clusterID,token}` JSON), since Ruru has no `RURU1:` exporter yet. The reliability guide now names Ruru, multi-service guarding, Guarding → Connection Details and the new setup flow, replacing the outdated "SwiftMesh Witness at `~/Documents/SwiftMeshWitness`" text.
- [x] The Cluster Map shows a Ruru chip above the Primary once a witness is configured. Each Mac polls Ruru's `GET /health` every 15 seconds, giving Ready, Recovering or Unreachable. The ownership line is solid, with **Lease held**, only while this Mac holds an unexpired lease. The poll is display only and changes no lease, fencing or output gating. The Ownership row shows Ruru's host.
- [x] Debug build passed with no new warnings in the changed files. 38 focused tests passed: RuruPairingCode (18, including Ruru-limit and Copy-JSON cases), MeshWitnessHealth (2, stubbed URLSession), MeshReliability and KeychainIsolation. I rendered the map to PNG offscreen in light and dark mode with a throwaway test, then removed the test. Not checked: a live `/health` against a deployed Ruru, the map inside the running app, and the Overview card, which doesn't show Ruru. Working tree changes, not committed; version and release metadata unchanged.

### 2026-10-06 — Ruru pairing code setup

- [x] SwiftMesh → Recovery and Pairing → **Set Up Ruru…** now leads with **Paste Pairing Code**. It decodes `RURU1:<unpadded base64url JSON>`, shows the service name, address and cluster ID for review, and saves only when you click Connect. Saving goes through `MeshWitnessSettingsStore` (Keychain) and then the existing `configureMeshRecovery()` path. The manual endpoint, cluster ID and token fields moved under Advanced. The Ownership row now has its button trailing and names Ruru. Codes are size-bounded, prefix- and version-checked and validated before any save, and errors never echo the code or token. The format and a synthetic fixture for Ruru's future exporter are in [RURU_PAIRING_CODE.md](RURU_PAIRING_CODE.md). New Join Codes still carry the witness. The sheet tells you that already-paired failovers need updating too. Lease, fencing and output gating are unchanged.
- [x] Debug Xcode build passed. 45 focused tests passed: 15 new `RuruPairingCodeTests`, plus MeshReliability, KeychainIsolation, StorageIsolation and ClusterSettings. The new tests cover valid import, malformed and unsupported codes, invalid configurations, failure preserving existing settings, and Join Code compatibility. No real Keychain access. Not checked: the sheet's visuals, a live Ruru connection (Connect doesn't probe the endpoint), and Ruru's exporter, which doesn't exist yet. Working tree changes, not committed; version and release metadata unchanged.

### 2026-10-06 — Remove outdated native views

- [x] Deleted about 22,600 lines of native UI the app could no longer reach: the twelve WebUI-only feature pages (Commands, Welcome Flow, Automations, Moderation, Game Tracker, Patchy, Sweep, Lookup, Announcer, Apple Intelligence, Analytics, Rewind) and their editors, the classic Overview dashboard, the old native Recordings library, the unwired Server Audit feature, the schema-driven SettingsView and unused Preferences components. Shared models moved to files named for them (`Services/SweepService.swift`, `Models/SlashCommandGroup.swift`, `Models/AppleIntelligencePersonality.swift`). `SidebarItem` lists only the host console; `AdminWebCopyTests` still checks every feature page exists in the WebUI.
- [x] The WebUI automation editor gained trigger-aware variable chips, the one gap found in the web workflows. Debug build and test build passed; tests not run. Working tree changes, not committed.

### 2026-10-06 — Sign-in handoff review

- [x] Discord sign-in started from any address other than the OAuth callback's (the LAN, `127.0.0.1`) always failed with "browser session no longer matches", because the state cookie was set on the wrong host. `/auth/discord/login` now moves the browser to the callback's host before starting.
- [x] Password sign-in was refused only by the page: the server accepted it through the public tunnel and with developer features off. It now refuses both (`local_auth_local_only`, audited), recognising tunnel requests by Cloudflare's headers or the public hostname.
- [x] A session that ended mid-use left the WebUI showing scattered errors; any `unauthorized` API response now returns to sign-in with "Your session ended" (a `reauth_required` response doesn't). Discord sign-in returns to the page that was open.
- [x] Reviewed and unchanged: the Mac app opens the public address; session cookies are HttpOnly and SameSite=Lax, Secure over HTTPS; sessions last 24 hours with no silent renewal; passkeys stay tied to the public origin; companion sign-in only returns to registered HTTPS hosts. Remote Control's app-redirect path was already removed.
- [x] Debug test build passed with five new auth tests; tests were not run, to avoid interrupting the running bot. Admin JavaScript parses. Working tree changes, not committed.

### 2026-10-06 — Remove the legacy rule store

- [x] Removed the hollow `RuleStore` and the old block-builder rule types (`RuleEngineModels.swift`); `Automations.Rule` in `automationStore` is the only rule model. Overview health, the WebUI overview, Analytics insights and the automation counts now read `automationStore` only. Fixed a bug this exposed: the media scan that fires "Media is added" automations checked the always-empty legacy store, so those automations never ran; it now checks enabled Automations. Debug build and test build passed; not exercised live. Working tree changes, not committed.

### 2026-10-06 — Remove the bot data provider layer

- [x] Removed `BotDataProvider`, `AnyBotDataProvider` and `LocalBotProvider`, which existed so views could show local or remote data. The classic Overview reads `AppModel` directly, and the dashboard now waits on `hasLoadedSettings` instead of the provider being set. Debug build and test build passed. Working tree changes, not committed.

### 2026-10-06 — Remove Remote Control mode

- [x] Removed the legacy Remote Control mode (the native app managing another Mac's bot), which the WebUI replaces: its dashboard, onboarding path, View menu, `swiftbot://auth` deep link, client services and models, the `/api/remote/*` routes, bearer-token sign-in, and `/api/auth/session`. The Discord sign-in no longer has an app-redirect path that skipped the OAuth state-cookie check and put the session token in a URL. Settings saved in Remote mode load as a standalone bot (setup appears if no token is set) and the old connection is no longer written back. Also deleted the unused `OnboardingGateView`.
- [x] Debug build and test build passed; new tests cover bearer rejection, `/api/auth/session` no longer returning the session, and loading old Remote-mode settings. Tests were not run, to avoid killing the live Debug bot. Working tree changes, not committed.

### 2026-10-06 — WebUI parity for 2.0

- [x] Added the remaining native-only host actions to the WebUI: automation simulation, Clear Cached Data, Activity export/clear, Kick & re-invite, and SwiftMesh node icons. All writes are admin + CSRF and fall under the router's failover read-only guard; destructive actions confirm first and are audited. The export is the same redacted report as native Activity › Export.
- [x] Rewrote the simulator's step trace (`AutomationService.traceSteps`): each step is traced on its own row, delay steps are reported rather than waited out, and log/AI steps show their output. Native and web build sample events from the shared `Automations.SimulationInput`. `SimulationResult` is now Codable.
- [x] Debug build passed; tests compile (embedded test-bundle signing still fails as noted 2026-10-05). Two new simulator tests were not run, to avoid killing the live Debug bot. All five flows checked in AdminPreview, which got fixtures for the new endpoints. Not exercised against a real Discord server. Working tree changes, not committed.

### 2026-10-05 — Readable witness owner names

- [x] SwiftBot now includes its configured SwiftMesh node name as optional witness request metadata. Name edits preserve the stable node ID, active term and monotonic permission deadline; older witnesses remain compatible. The separate witness shows readable names in Overview and Activity, keeps IDs in Bot Details, and supports local nicknames for already-installed bots without restarting the authority or tunnel.
- [x] Debug Xcode app/test build and all 16 MeshReliabilityTests passed, including name transmission, deadline preservation through rename, release, and invalid-name omission. The witness's 43 tests passed, including old requests/settings, identity and conflict checks, restart quarantine, schema upgrade, and saved nicknames. Existing unrelated SwiftBot warnings remain; changed Swift files produced no new warnings. Working tree changes, not committed; SwiftBot version/release metadata unchanged. Live bot installation and native visual checks remain pending.

### 2026-10-05 — Witness Cloudflare Internet Access

- [x] Adapted SwiftBot's Cloudflare API/DNS setup and connector supervision into the separate `~/Documents/SwiftMeshWitness` app. Added native setup with Keychain credentials, a dedicated witness tunnel, safe DNS conflict handling, a bundled Intel/Apple silicon connector, pause/resume, and startup/quit cleanup. The witness no longer needs an externally configured reverse proxy. SwiftBot's code and live Cloudflare configuration were not changed; validation is recorded in the witness repository. Working tree changes, not committed.

### 2026-10-05 — Separate native SwiftMesh Witness repository

- [x] Created the independent Xcode/Git repository at `~/Documents/SwiftMeshWitness`, targeting macOS 15.0 with a universal Intel/Apple silicon Release app for the planned Invercargill 2012 Mac mini. Ported the existing lease API into a UI-free native framework with monotonic expiry, commit-before-grant, restart quarantine, and a lifetime database lock; added SwiftUI status/menu bar controls and Keychain-only connection credentials. SwiftBot's wire client remains compatible.
- [x] Updated the reliability guide to use the separate native witness as the preferred authority. It requires a logged-in user session and external HTTPS forwarding in this initial version. Builds/tests were run in the witness repository; no SwiftBot code, live configuration, remote Mac, login registration, power settings, or tunnel was changed. Deployment and actual Sequoia/OpenCore UI checks remain pending.

### 2026-10-05 — SwiftMesh recovery with the WebUI as the main interface

- [x] Kept configured placement separate from elected ownership, persisted peer addresses and monotonic terms, and added authenticated health plus coordinated failover/return. The active owner freezes mutations and drains automation effects; the returning Primary catches up before the old owner closes Discord and acknowledges transfer. Automatic return defaults to 60 seconds of stable health. Each Mac keeps its own WebUI hostname, tunnel credentials, companion apps, browser sessions, and passkeys.
- [x] Added revisioned, allowlisted shared-state snapshots with atomic recovery, per-node Ed25519 approval for encrypted credential fetches, chronological conversation cursors, command cooldown replication, and durable automation checkpoints. Delays resume after promotion; unacknowledged actions are held for review. Replicated approvals contain public keys only. Added bounded, durable outbound polling for typed AI, Wiki, and playlist computation, with term/deadline checks, deduplication, and local fallback.
- [x] Added an optional independent ownership witness, local monotonic output/write deadlines, native witness/pairing controls, and the [setup and rollout guide](SWIFTMESH_RELIABILITY.md). The Python witness uses SQLite, exclusive lease transactions, monotonic expiry, and a full lease quarantine after restart. No witness, tunnel, OAuth callback, or live second Mac was configured or deployed.
- [x] Debug Xcode app/test build and 143 focused tests passed across recovery, sync, security, automations, output guards, DM handling, and WebUI suites. Seven witness tests, admin JavaScript parsing, and `git diff --check` passed. New Swift files lint clean; existing repository/configuration warnings remain. Live two-Mac failure/return and visual UI checks remain unexercised. A sudden outage can still lose unsynced events/checkpoints, and Discord effects are not exactly once. Working tree changes, not committed; version/release metadata unchanged.

### 2026-10-05 — Admin web SwiftMesh pairing

- [x] Added “Pair this Mac” on the active Primary’s web SwiftMesh page for admins. An authenticated, CSRF-protected POST issues the existing native Join Code, generating the Primary’s shared secret if absent and otherwise reusing it. The dialog opens SwiftBot locally through its existing join deep link and offers a clipboard fallback; native confirmation/onboarding remains in place. Links are excluded from snapshots and audit messages, returned with no-store headers, and removed from the dialog on dismissal. Standby/worker web mutation guards remain intact.
- [x] Debug app build and all 41 AdminWebServerAuthTests/AdminWebCopyTests passed. JavaScript parsing and mocked pairing-link, clipboard, and dismissal checks passed; no live second Mac was paired. Existing unrelated warnings remain. Working tree changes, not committed.

### 2026-10-05 — Startup log diagnostics

- [x] Removed the duplicate gateway-connect message and added the process ID to the connection-layer log. SwiftMesh settings now explain when an empty shared secret blocks mesh requests; repeated missing-secret authentication warnings are limited to once per minute, with HTTP 401 enforcement preserved.
- [x] Debug app build and ClusterSecurityTests passed, including repeated rejection without a secret and the open health endpoint. Existing unrelated warnings remain. Only one SwiftBot process was running when inspected; no live configuration or secrets changed. Working tree changes, not committed.

### 2026-10-05 — Discord server icons

- [x] Discord’s Servers rows now show circular server icons from Discord’s CDN, with the existing server symbol while loading, on failure, or when no icon exists. Cached icon hashes survive relaunches, older caches decode without icons, guild updates refresh/remove icons without rerunning guild-create work, and guild removal/cache clearing discard references. SwiftMesh live snapshots include optional icon hashes for standby consoles while preserving compatibility with older nodes.
- [x] Debug Xcode app build and `git diff --check` passed. Existing unrelated build/lint warnings remain. No live relaunch or visual verification performed; icons populate when the updated app receives guild metadata. Working tree changes, not committed.

### 2026-10-05 — Recording folder controls and hidden exports

- [x] Moved folder enable switches to the trailing edge, matching the other settings controls. Temporarily excluded the automatically managed Exports source from native folder controls, counts, scanning, the shared media library, and folder health monitoring. Stopped automatic Exports source insertion. Saved configuration and files are preserved; manually configured folders named Exports stay visible.
- [x] Debug build and eight media/HLS tests passed, including regressions for managed-source exclusion, saved-configuration preservation, and preventing automatic Exports creation. The test run needed a refreshed test bundle and recursive signing after Xcode's embedded-bundle signing failed; no project signing settings changed. `git diff --check` passed. Updated controls have not been relaunched for visual QA. Working tree changes, not committed.

### 2026-10-05 — Recordings host page

- [x] Added Recordings after Integrations and before Activity, using the shared console header and surfaces. Moved local recording folders and Fast Start controls out of General, with an indexed-library summary, background folder availability checks, scan feedback, and Refresh. Browsing/playback remain in the Web Interface; local folders remain editable on Fail Over/Worker nodes and in remote-mode preferences.
- [x] Debug build, seven focused sidebar/WebUI mapping tests, and `git diff --check` passed. No folder settings changed during verification. Deferred live relaunch because the app had an active folder-editing session; the new page still needs visual QA. Working tree changes, not committed.

### 2026-10-05 — Discord service page

- [x] Added Discord directly below Overview in the native sidebar, using the shared console header, summary, sections, and viewport. Moved auto-connect, bot token management, invites, and permissions out of General; tokens are managed in a sheet with existing verification/replacement safeguards. Added known servers and gateway/test diagnostics, plus Start/Stop/Restart controls with the existing cluster-aware confirmations. Overview's Discord card and token quick action open the page.
- [x] Debug build and 18 focused sidebar, console snapshot, and WebUI mapping tests passed. General retains Dock/menu bar appearance, app startup, recordings, setup, and cache preferences. Discord is classified as native-only for host credential management; cluster output gates and failover read-only settings are preserved. Working tree changes, not committed.
- [x] Relaunched the development app and verified Overview's Discord card opens the new page, sidebar placement stays stable, and token management opens in a sheet. Confirmed all services healthy after reconnect; no credentials or settings changed. Replaced action-bearing LabeledContent rows with ConsoleSettingRow after the live check exposed missing token/invite buttons in the accessibility tree. Dark mode, narrow-window, and final accessibility interaction checks remain unexercised.
- [x] Used the existing Discord SVG for its sidebar row, with the same semantic primary/accent tint as other navigation icons. General's Discord shortcut opens the main window.

### 2026-10-05 — Subdomain editor sheet

- [x] Replaced the inline subdomain field with a read-only value and Add/Edit action. The native sheet holds a separate draft, previews the full hostname, and preserves the saved and pending address on Cancel. Save retains existing lowercase/filter behavior and the active tunnel's Apply Changes/Revert workflow.
- [x] Debug build and `git diff --check` passed with no new warnings. Live modal interaction was not exercised; no public address or tunnel configuration was changed. Working tree changes, not committed.

### 2026-10-05 — Credential editor sheets

- [x] Replaced inline Cloudflare API token, SwiftMesh shared secret, and local fallback password fields with compact status rows and Add/Manage/Replace actions. Credential drafts live in native sheets; Cancel leaves saved values unchanged. Cloudflare still verifies tokens before saving, and mesh secret replacement retains a warning and confirmation. Existing integration credential sheets remain intact.
- [x] Debug build and `git diff --check` passed; existing unrelated lint warnings remain. Relaunched the development app and confirmed the compact Cloudflare status row. Further live sheet checks stopped when the user began navigating the app; no credentials were edited. Working tree changes, not committed.

### 2026-10-05 — SwiftMesh Health & Work cards

- [x] Matched Overview’s Services layout: four equal-width cards, 42pt icon tiles, stacked titles/values/details, 18pt padding, 16pt corner radii, and the same quiet surfaces. Narrow widths use a 2 × 2 layout. Diagnostics stay read-only. Debug build and `git diff --check` passed; updated cards have not been relaunched for visual QA. Working tree changes, not committed.

### 2026-10-05 — SwiftMesh console and sidebar layout fix

- [x] Reproduced SwiftMesh navigation shifting the sidebar upward and hiding the detail header. Bound the split-view detail to its actual viewport and moved SwiftMesh Status/Settings into the same single scrolling console page, removing the competing dashboard viewport. Removed the app window’s redundant 1200 × 760 minimum so RootView’s per-mode sizing takes effect.
- [x] Added the Overview-style service summary for node identity, configured/runtime roles, leader term, and membership. Grouped work/latency/reclaim/gateway diagnostics, shortened single-node maps, and made diagnostic/configuration columns adaptive. Existing polling, pairing, promotion, handover confirmations, and cluster output gates are preserved.
- [x] Debug build passed with no warnings in the changed Swift files; `git diff --check` passed. Relaunched the development app and visually verified Overview ↔ SwiftMesh, Status ↔ Settings, and scrolling to lower diagnostics: sidebar and headers remain correctly positioned. Confirmed the bot reconnected and all four services reported healthy. Multi-node/failover and dark/accessibility modes were not exercised. Working tree changes, not committed.

### 2026-10-05 — Web Interface website address

- [x] The summary shows Website with the public hostname when Internet Access is configured, retaining the configured hostname while its tunnel reconnects. Local Address appears only without a configured tunnel hostname. Debug build and `git diff --check` passed. Working tree changes, not committed.

### 2026-10-05 — Overview styling across the native console

- [x] Adopted the existing Overview as the approved styling baseline. Activity now shares its page header, glass surface, spacing, export action, accessible filters, and actionable empty state; SwiftMesh sections use the same console surfaces. Shared headers, summary facts, and Overview diagnostic sections adapt to narrower windows, with a 1040 × 700 local-console minimum.
- [x] Replaced ambiguous HTTPS status with separate local transport, public tunnel access, and HTTPS policy. Service issue details wrap and Review actions name their service for accessibility. Connection-test availability reflects the existing cooldown and explains missing-token/cooldown states.
- [x] Updated DESIGN.md, AI_CONTEXT.md, and the obsolete console proposal to reflect the approved baseline and actual implementation. Debug `xcodebuild` passed; no warnings in changed Swift files and `git diff --check` passed. Existing unrelated repository warnings remain. Updated screens have not been launched for visual QA; hosted XCTest was not run against the live bot. Working tree changes, not committed.

### 2026-10-04 — Recording discovery and playback stability

- [x] Fixed open-ended/suffix byte ranges and invalid-range responses; pinned each playback to its chosen original, completed fast-start remux or hardware copy, so newly prepared files cannot change byte offsets midstream. Fast-start remuxes publish atomically. Authenticated mesh playback choice lets remote nodes select their completed copies; old nodes fall back to originals. Stream requests now use a bounded 30-second timeout.
- [x] Removed per-file AVFoundation/hardware-codec probing from discovery. Incomplete/unavailable folder scans retain prior items while successful scans honour deletions and source changes. Remote libraries share requests, refresh in the background with a 30-second freshness window and five-minute outage retention; independent nodes load concurrently. Background UI refreshes preserve the active video/selection, and superseded library requests cannot replace newer results. Playback errors offer an explicit retry without switching a running stream.
- [x] Debug app and test-target builds passed; 10 standalone XCTest checks passed against built RecordingsKit plus the production range parser (discovery/outage/recovery/deletion/disable, MP4 remux, HLS/AAC and traversal). An additional isolated check of the production remote-cache methods passed shared cold loads, outage retention, expiry and recovery. Admin JavaScript syntax and active-player/selection/out-of-order refresh checks passed. Existing repository warnings remain; hosted XCTest was not launched. Live gameplay streams and multi-Mac failure/recovery still need verification after installation. Working tree changes, not committed.

### 2026-10-04 — Rewind conversation highlights

- [x] Words, phrases, emoji and historical comparisons now use human-only daily counts even when bot messages are archived. Activity totals keep their original meaning. Legacy days recover from complete retained message shards; incomplete/expired mixed counts are omitted. Personal signature evidence counts distinct days across interleaved imports, and frequency fallback preserves the multi-day spam guard. Debug app/test-target build and isolated production-store checks passed for bot exclusion, persistence, legacy recovery/expiry, interleaved imports and fallback spam. Hosted XCTest was not launched to avoid interrupting the running bot. Working tree changes, not committed.


### 2026-10-04 — ShipHook publishing blocker

- [x] Diagnosed the supplied release log: archive, signing, notarization and stapling succeeded, then ShipHook aborted while copying `docs/release-notes/1.27.1.html` onto itself. Fixed the publisher in the sibling ShipHook checkout using a same-file guard; 14 isolated stable/beta publishing checks pass, including symlinks, hard links, external/replacement notes, missing notes and no notes. Added an upstream-compatible patch and deployment instructions in `Documentation/SHIPHOOK_RELEASE_FIX.md`. Refreshed SwiftBot's timestamp build to `2026100415` and regenerated the project without unrelated drift; marketing version remains 1.27.1. Local and live signed stable feeds remain 1.27.0 (2026100220), deliberately preserved until real publication. Working tree changes, not committed.
- [x] ~~Deploy the corrected bundled ShipHook publisher and retry publication~~ — resolved: ShipHook published 1.27.1, 1.27.2 and 1.27.3 on 2026-10-04 (`docs/appcast.xml` at 1.27.3 / 2026100422).
- [x] SwiftBot Release build passed with local signing disabled; verified built Info.plist version/build and preserved Sparkle URL/key. ShipHook Debug build passed and its embedded publisher matches the corrected script. Sparkle pipeline validation passed; upstream patch applies cleanly. Existing app/dependency warnings remain.

### 2026-10-04 — Rewind DM activity filter

- [x] Added a per-server “Only DM active members” toggle in Rewind recap drops, defaulting on for new and existing settings. Scheduled/manual sends and recipient previews require 10 messages across 3 days in the last 30 calendar days in that server, plus participation in the recap period; disabling restores the broader message/voice audience. Bots and opt-outs remain excluded, and sending verifies current guild membership. Debug app build-for-testing passed; isolated production archive checks covered thresholds, recent-window/year boundaries, guild isolation, count-only persistence and toggle migration/round trip. Admin JavaScript syntax and toggle rendering/save checks passed. XCTest cases compiled; the hosted suite was not launched to avoid interrupting the running bot. Working tree changes, not committed.

### 2026-10-04 — SwiftBot 1.27.1 release preparation

- [x] User selected all pending checkout changes for this patch release. Updated marketing version to 1.27.1 and timestamp build to 2026100414; regenerated the Xcode project with only the expected version changes relative to its prior generated state. Prepared `docs/release-notes/1.27.1.html` covering the WebUI, passkeys, Game Tracker, Sweep, Rewind, update controls and credential storage changes. Dependency notices, JavaScript syntax/highlight checks and whitespace validation passed.
- [x] Verified the published and local stable feeds both advertise signed 1.27.0 (2026100220), with a reachable download and an empty beta channel. Preserved ShipHook's published feed until it creates the real 1.27.1 archive/signature; the repository validator explicitly permits this pre-publish mismatch, despite AGENTS.md's general match requirement.
- [x] Release build passed; verified the built Info.plist advertises 1.27.1 (2026100414) and preserves the stable feed URL and Sparkle public key. All pending changes prepared as a local release commit; no push or publication.
- [x] ~~ShipHook handoff~~ — 1.27.1 shipped. Real HTTPS passkey enrollment/sign-in and unattended update installation remain manual checks (tracked under **SwiftBot 2.0 Milestone**); the hosted test suite has not been relaunched during this prep to avoid interrupting the running bot.

### 2026-10-04 — Quieter passkey login action

- [x] Kept Continue with Discord as the primary login action and changed passkey sign-in to a secondary “Use a passkey” text control with keyboard focus and disabled styling. The existing explicit WebAuthn ceremony and capability checks remain unchanged. Browser preview and inline JavaScript syntax checks passed; Debug app build passed. Working tree changes, not committed.

### 2026-10-04 — Passkey preferences styling

- [x] Replaced the nested sign-in form with the shared grouped preferences layout: compact icon rows, saved-passkey names and dates, a quiet saved count, and an inline labelled name field/Add passkey control that stacks on narrow screens. Styled loading, unsupported-browser and error states consistently; added keyboard form submission, duplicate-submit prevention and live setup feedback. Passkey management now opens in a shared modal from a single compact Preferences row; saved credentials, setup, and recovery guidance live in the dialog, with Done/close returning to Preferences. Existing WebAuthn endpoints, enrollment checks and removal behavior remain intact. Debug app build and JavaScript syntax checks passed; fixture browser checks covered saved/empty/error states and light/dark appearance. No real credential changes or passkey ceremonies were performed. Working tree changes, not committed.

### 2026-10-04 — Weekly highlights follow actual usage

- [x] Every “This week” metric now competes for up to three slots: all zero values are excluded, including drops to zero; command issues receive priority, meaningful changes and relative feature usage determine the remaining order, and each feature appears at most once. Busy unchanged features can appear. Added backward-compatible daily counters for successfully spoken Discord messages (including coalesced reads, excluding previews/failures), delivered Patchy notifications, completed tracked play sessions and messages deleted by Sweep; existing command, voice, Rewind message and recording counts also participate. Highlights open the relevant feature or seven-day Analytics. New feature history starts with this build. Debug build-for-testing passed, including new persistence/migration and speech completion test assertions; isolated checks against the production stats store passed date filtering, persistence, session recording and legacy decode. JavaScript checks passed zero filtering, increased-use ranking, deduplication, unavailable message history and empty states; browser verified zero-failure replacement by Announcer and its navigation. Hosted XCTest was not launched to avoid interrupting the running bot. Working tree changes, not committed.

### 2026-10-04 — Web UI overview scan and freshness

- [x] Reduced operational status to four essentials with expandable diagnostics; translated the main cards into plain-language Discord connection, connection quality, Mac role, and bot activity summaries, preserving exact technical measurements in Show details. Reconnecting/stopped states suppress old responsiveness claims, backup/helper roles explain their output responsibilities, and quiet activity reads as normal inactivity; moved channel/server-grouped voice sessions beside one activity feed with All/Voice/Commands/Errors filters and Activity navigation. Added optional voice join timestamps for elapsed durations (older servers retain their join text). Replaced the voice graph with a dynamic “This week” section focused on meaningful changes and issues: command failures, and voice/message changes of at least 10% with minimum differences of 5 sessions, 1 hour, or 50 messages. Uses the stronger voice signal, adapts to one–three highlights, and collapses to a steady/no-activity summary when there are none. Routine counts, member churn, and repeated peak facts remain in Analytics; highlights open seven-day Analytics with the corresponding series. Uses an independent seven-day snapshot. Attention items are compact rows with direct review actions (failures open Activity filtered to errors); the section disappears when clear. The last-updated indicator sits beside the summary chips to avoid an empty header row; refreshing is automatic, with no manual refresh button. Overview polls every 15 seconds while visible, usage refreshes every minute, and failed/aged refreshes show cached status with neutral health indicators. Debug app build and inline JavaScript syntax checks passed; browser checks covered filters, disclosure, voice duration/escaped names, weekly totals, metric drill-down, missing message history, zero-command/previous-week states, failed refresh/recovery, and legacy responses. Existing build warnings remain. Working tree changes, not committed.

### 2026-10-03 — Sweep suggestions and previews

- [x] Suggestions: at most one card per channel (the best fit), stricter triggers (dedupe ignores repeated short chat under 15 characters and needs 8+ duplicates making up 10%+ of the sample; noise and keep-latest need more volume), and a card only appears if its dry run would tidy at least 10 messages or 5% of those checked. Cards are ranked by how much they'd tidy; the web shows the top 4 with "Show more". Dismissing hides that channel + strategy for 30 days (`SweepSnapshot.dismissedSuggestions`). Old snapshots collapse to one card per channel on load.
- [x] Previews: `SweepRunReport.groups` (`SweepActionGroup`) counts every action by kind and reason with top authors and three examples, accumulated across clear passes. The web report shows a headline plus one row per group with a share bar and an Examples disclosure, instead of listing every message; older reports are grouped client-side. Suggestion projections now persist only a 60-action sample. Added `SweepSuggestionEngineTests` (compiled with build-for-testing, not run). Native Sweep previews still list messages.

### 2026-10-03 — Web UI host controls

- [x] Web Settings gained a Bot group (start, stop, restart; a permissions check that matches the native sheet, with re-invite links) and Software updates (check now, automatic/unattended toggles, install and restart). Announcer gained Test and Reconnect, Welcome Flow gained Send test plus a refreshable invite picker for invite-role rules, and the Sweep editor gained Send test MVP. All go through `POST /api/bot/*`, `/api/updates/*` and siblings (admin + CSRF; the failover read-only gate at the router still applies), audit-logged. Permission REST calls moved into `BotPermissionsProbe`, shared with the native sheet.
- [x] `AppUpdater` now takes over Sparkle's install-on-quit for unattended downloads (`willInstallUpdateOnQuit` returns true) and keeps the install handler, so a long-running bot can be updated without quitting by hand; native Settings › Updates shows Install and Relaunch when one is waiting. Sparkle still installs on quit if nobody does, but its later "impatient" reminder no longer appears. Debug build, admin JS syntax check and AdminPreview walkthroughs passed; Xcode tests not run (they stop the live bot). Working tree changes, not committed.
- [ ] Verify an actual unattended download → web Install against a real appcast. The web gaps listed here were closed on 2026-10-06 (see that entry). SwiftMiner's single relay toggle was already on the web; recording folders are native-only by design.

### 2026-10-03 — Optional Web UI passkeys

- [x] Added Discord-linked admin passkey enrollment, sign-in, listing and removal using a pinned Swift WebAuthn verifier. Enrollment requires Discord login within five minutes; sign-in requires WebAuthn user verification and refreshes Discord authorization to recheck MFA and current access rules. Credentials and OAuth refresh grants stay in Keychain, with atomic updates and single-use browser-bound challenges. Added login and Preferences controls, dependency notices, and signed-credential HTTP tests. Debug build, 56 focused authentication/access/copy tests, JavaScript syntax and notice-generation checks passed. Working tree changes, not committed.
- [ ] Verify a real Safari/Chrome passkey ceremony against the configured Cloudflare HTTPS hostname. Passkeys are scoped to one hostname and Mac; SwiftMesh replication and member enrollment are deferred. Discord remains recovery and cross-node fallback.

### 2026-10-02 — Hardware recording streams

- [x] Added required hardware H.264 streaming copies capped at 1920/1280 pixels on the long edge with 8/3 Mbps video targets and 128 kbps AAC; preserved source frame cadence and originals. Auto playback uses a two-rendition HLS master; remote SwiftMesh MP4 playback forwards quality requests. Encoding is serialized, completed files are published atomically, and the newest settled recording prepares in the background. Transcode and HLS caches each prune old entries above a soft 10 GiB budget while retaining entries used within the last hour.
- [x] Debug app build, isolated hardware encoding/HLS/traversal checks, all eight focused Xcode `HLSPackagerTests` (including AAC preservation), and admin JavaScript syntax validation passed. The initial test-target compile blocker in unrelated `VoiceUntilEmptyTests` was resolved by concurrent work. First playback still waits for whole-file preparation; representative gameplay quality and browser adaptation need manual validation. Working tree changes, not committed.

### 2026-10-02 — Announcer empty-channel speech and diagnostics

- [x] Skip departure speech when no humans remain in the same guild/channel, avoiding pointless DAVE sole-member retries; clear the retry streak on owner recovery and include saved auto-join/channel settings in disconnected diagnostics. Debug Xcode build and all 36 targeted announcer/diagnostics tests passed; live Discord verification remains. Working tree changes, not committed.

### 2026-10-02 — Web recordings game details

- [x] Added a game detail header with Steam description, genres, developer and aggregate user review percentage above recordings; authenticated same-origin metadata with an hourly cache and unavailable fallback. Working tree changes, not committed.

### 2026-09-02 — SwiftMiner Discord avatar startup recovery

- [x] Resolve linked SwiftMiner users through Discord REST when the gateway cache has not supplied their avatar hashes since startup. The companion `/v1/users` response now returns real Discord avatar URLs immediately without probing every member in larger servers, while users with no custom avatar retain Discord's generated fallback.

### 2026-08-28 — SwiftBot 1.24 release prep

- [x] Bumped the marketing version to 1.24 and the build number to 2026082810. The six commits since the published 1.23 build (`2026082212`) were still carrying that already-released version identity, which would have left Sparkle with nothing to offer and collided with the existing `v1.23` tag and GitHub release.
- [x] Fixed the admin web Game Tracker view calling `escapeHtml` where the helper is `escapeHTML`. The argument is evaluated before `.map` runs, so every configured player hit a `ReferenceError` that left the player list and recent activity blank; only the zero-player placeholder path rendered, which is why it went unnoticed.
- [x] Moved the finals.id latest-round path into `FinalsIDAPIClient` so the player identifier is percent-encoded by the same rule as the rank endpoint. The call site had been interpolating it raw, so an identifier with a space or `#` silently reduced session summaries to duration alone.
- [x] Charged the read-aloud thread's per-author cooldown only after a message clears the self/webhook/bot filters, instead of at the channel check. A post the announcer never read was spending the author's budget and silencing the message that followed.
- [x] Pointed `scripts/validate_sparkle.sh` at `docs/appcast.xml` — the file the deploy workflow rsyncs over `Website/public/` and therefore actually serves — and made it fail when the checkout's build number is already published in the feed. It had been validating a `Website/public/appcast.xml` stale at 1.22.10 while 1.23 was live.
- [x] ~~`Website/public/appcast.xml` remains stale at 1.22.10~~ — file removed; `docs/appcast.xml` is the only stable feed.

### 2026-08-27 — Multi-provider Game Tracker, admin web parity, and presence sessions

- [x] Generalised the Game Tracker wiring for multiple game APIs: provider descriptors now declare their own auth style (bearer / API-key header / query key), default base URL, and capabilities, with connections stored per provider and credentials keyed in the Keychain as `game-provider-token-<providerID>`. Legacy finals.id settings and its Keychain item migrate on first load.
- [x] Replaced the finals.id `switch` with a `GameProviderRegistry`, so registering a provider is one catalog entry plus one client. Readiness checks are capability-aware — a provider that cannot report a ranked score is never asked for one and needs no rank endpoint.
- [x] Wired Game Tracker into the admin web UI (nav entry, view, `/api/gametracker` snapshot and manual check), closing the native-sidebar parity test that blocked the branch.
- [x] Added presence-driven play-session tracking: `PRESENCE_UPDATE` is now dispatched (the `GUILD_PRESENCES` intent was already in the identify bitmask), sessions debounce client restarts behind a grace window, short sessions are discarded, and a session summary is posted from real match data — or duration alone for games with no stats provider.
- [x] Corrected the latest-round decoder against a real finals.id payload: the queue field is `mode`, not `node`, which previously decoded to nil against live data while a self-matching fixture passed. Collections now decode defensively and `partyMembers` accepts an object or an array.
- [x] ~~Confirm finals.id authentication, ranked-score endpoint, rounds listing and queue mode~~ — done 2026-10-01: the public API shipped at <https://api.finals.id/>; the provider was rebuilt against it and verified with a personal key. See `FINALS_ID_API_CONTRACT.md`.

### 2026-08-27 — Game Tracker service and finals.id provider preparation

- [x] Added Game Tracker as a first-class sidebar service with provider-neutral game profiles, per-player Discord destinations, current ranked-score baselines, scheduling controls, recent activity, and reusable provider capability metadata.
- [x] Added finals.id as the first provider with a compact Integrations connection card, Keychain-backed credentials, Primary-only daily scheduling at 9 AM local time, durable per-season SR baselines, and change-only Discord embeds.
- [x] Modelled the proposed latest-played-round response for future session features while keeping combat score and generic score fields ineligible for SR announcements.
- [x] ~~Confirm finals.id authentication, endpoint template, player identifier and SR field~~ — done 2026-10-01; see `FINALS_ID_API_CONTRACT.md`.

### 2026-08-26 — Announcer participant departures

- [x] Announce human departures from an active Announcer channel, including moves to another voice channel, while suppressing bot/self departures and allowing the final goodbye to drain before Until Empty pauses or disconnects.

### 2026-08-25 — Announcer post-DAVE idle recovery

- [x] After a real DAVE failure and successful automatic rejoin, arm one media refresh before the next announcement only when the recovered session has been media-idle for 20 minutes; healthy sessions never reconnect solely because they are quiet, and the queued read survives the controlled refresh.
- [x] Preserve the terminal native DAVE failure across teardown, label earlier connection failures as historical after recovery, clear stale Announcer failure health on resume, and state explicitly that UDP keepalive success proves only a local datagram write—not remote Discord media receipt.
- [x] Require 30 seconds of healthy voice after an automatic rejoin before refunding its retry budget, preventing rapid DAVE participant churn from looping indefinitely through fresh attempt-one reconnects.

### 2026-08-21 — SwiftBot 1.23

- [x] Bumped SwiftBot’s marketing version to 1.23 and its build number to 2026082111 for the Apple-native voice pipeline release.

### 2026-08-21 — Apple-silicon voice pipeline visibility

- [x] Added Instruments signposts around PCM frame preparation and Opus encoding, making per-frame voice latency inspectable without logging audio or payload data.
- [x] Replaced scalar final-frame padding with Accelerate/vDSP's hardware-tuned vector clear path while keeping the same fixed 20 ms Opus frame contract.

### 2026-08-21 — Swiftbot Opus 0.2.0 voice resilience

- [x] Upgraded SwiftBot to the maintained `swiftbot-opus` 0.2.0 release, which adds typed encoder controls, in-band FEC decode support, packet-loss concealment, and sanitizer-backed malformed-packet coverage.
- [x] Tuned Discord announcement output to the reliable 48 kHz stereo speech profile (96 kbps constrained VBR, FEC, 10% expected-loss budget) and added per-connection packet count, byte count, encode latency, queue delay, and UDP send-failure diagnostics to the redacted voice export.

### 2026-08-21 — Gateway close-code accuracy and release hygiene

- [x] Stopped a socket SwiftBot retired itself from pinning its "going away" close code to the dashboard, which held the Overview header on "Action Required" indefinitely and advised a token/intents check while the gateway was healthy. Close codes are now reported only for the live connection generation, RESUMED clears them alongside READY, and only the codes an operator can act on (4004, 4010-4014) raise critical severity.
- [x] Treated AMD's sitemap as a floor rather than an answer: the scan walks release months backwards until it finds a live release, so a sitemap lagging weeks behind no longer passes off a stale driver as a healthy "no new release" result. Sources can now attach non-fatal diagnostics that Patchy writes to its log, making scraping decay visible before it becomes silently missed releases.
- [x] Stopped a synthesizer that changes output format mid-utterance from being merged under the first chunk's format, which resampled the whole render at the wrong ratio and played back stretched and distorted. Mismatched chunks are now reconciled and logged, `copyFrames` bounds-checks the destination, and an Int16 synthesizer no longer merges to silence for want of a matching branch.
- [x] Wrote three test files back into the test target — `LogExporterTests`, `StorageIsolationTests`, and `VoiceTTSSourceTests` existed on disk but had never been added to the generated project, so they had never run. The suite is 385 tests with them included.

### 2026-08-19 — libdave-swift 3.0.0

- [x] Upgraded the DAVE dependency to 3.0.0, retained the acknowledged Discord gateway outbox contract, and adopted structured libdave diagnostic events plus export-safe post-mortem traces.
- [x] Surface MLS roster members missing from Discord's announced voice session, include structured failure classifications in diagnostics, and purge persisted DAVE identities when the bot account is signed out or switched.
- [x] Validated live on 2026-08-21 instead of in a disposable channel, the MLS transition path having no offline coverage. Two full sessions completed the handshake through to `transitionActivated`/`mediaReady`, delivering 1144 encrypted frames with zero encrypt failures, zero keepalive failures across 449 attempts, and a clean teardown and re-establish across a rejoin and an app restart.

### 2026-08-19 — Announcer DAVE transition and external-disconnect recovery

- [x] Accept Discord's epoch-1 DAVE Prepare Epoch form that omits `transition_id` for a zero-ID sole-member reset, allowing the documented follow-up transition to establish its fail-closed MLS state instead of classifying the voice session as malformed.
- [x] Interpret SwiftBot's own null voice state as a Discord-side disconnect when it was not requested locally; log it explicitly and run one controlled background recovery without double-counting the old voice socket's expected close as another failed attempt.
- [x] Simplified each channel's Announcer editor to its saved Voice Channel, Connection, Reads From, and Behaviour controls; removed the local-only Advanced and Testing panels and the non-persisted join/leave checkboxes.
- [x] Made Announcer voice introductions real: when a human joins an already-active configured Announcer channel, SwiftBot now speaks “Name has joined,” logs the action, and ignores bot arrivals. When that arrival triggers an automatic join, the same introduction is queued until the media path is ready.
- [x] Reorganised the Announcer page into summary, Current State, Voice Channel Configurations, a combined responsive Announcement section, and full-width Recent Activity—preserving each existing control while removing the lower 2×2 card grid.
- [x] Clarified Announcer's one-session model: startup and the UI reconnect control now select the first enabled voice-channel configuration, while explicit `/announce join` and in-flight recovery remain on their deliberately chosen channel. The Current Voice Channel metric shows a channel only for a live connection.
- [x] Expanded exported Announcer diagnostics into a higher-signal flight recorder: all 200 retained voice events plus the active target, last voice-state observation, recovery budget, leave-ack ownership, preservation flags, and queued join-introduction state.
- [x] Added a dedicated Help menu export for a compact, redacted Announcer diagnostic bundle containing only the Announcer state, voice transport/DAVE health, and 200-event voice flight recorder.

### 2026-08-18 — Announcer operator controls and quiet-presence hardening

- [x] Added `/announce disconnect`, which leaves the caller's configured Announcer channel and persists a one-hour manual hold. Automatic startup, event-driven joins, and recovery stay suppressed until the hold expires; `/announce join` or `/announce rejoin` clears it immediately.
- [x] Made the existing bounded voice recovery visible as a five-minute circuit breaker after its retry budget is exhausted, with its reason, retry count, and timing included in diagnostic exports.
- [x] Expanded the quiet health watchdog to validate the complete media path, UDP keepalive failures, and stalled active speech rather than trusting a connected WebSocket alone.
- [x] Updated Until last person leaves to pause speech immediately when the room empties, then disconnect after a configurable 5–120 second grace period (30 seconds by default). A returning human cancels the leave and resumes reads.
- [x] Added default-on repeated-speaker suppression: the first message identifies the author, then subsequent consecutive reads omit the name for up to two minutes. A different speaker, a new Announcer session, or a two-minute quiet gap restores attribution.

### 2026-08-18 — Replay-safe voice handshakes

- [x] Treat a replayed Discord voice handshake for the active session as idempotent, and route a genuinely new handshake that races an old active pipeline through the existing clean-rejoin flow instead of failing the Announcer with a busy-pipeline error.
- [x] Preserve the last 20 main-gateway reconnect causes, close codes, generations, and backoff delays in the activity log and diagnostic export, so a repeat gateway drop can be tied to its source rather than inferred from a transient status label.

### 2026-08-17 — Announcer stuck-recovery escape hatch

- [x] Bound queued DAVE/media recovery: if the announcer remains paused in recovery for 60 seconds, its existing health watchdog now initiates the normal clean voice rejoin instead of leaving it silently connected forever.
- [x] Added voice pipeline state, latest 50 voice events, UDP keepalive history, live transport ownership, voice-resume state, and DAVE/MLS transition diagnostics to exported diagnostics, so voice failures are no longer hidden by noisy main-gateway reconnect logs.
- [x] Ported SwiftMiner's window-attached export progress sheet, so diagnostics visibly prepare before the save sheet appears.

---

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
