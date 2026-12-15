# WebUI playback, sessions and startup

15 December 2026 · [Checklist](REMEDIATION.md) · [Previous measurements](RELIABILITY-2026-12-15.md) · [Design rules](../WEBUI_DESIGN.md)

**Recordings now keeps the full timeline when metadata arrives late.** The fixture supplies a four-second video fragment and a 60-second source duration. Previously a late probe replaced the timeline with the fragment length, preventing a user from seeking to later windows. The same sequence now keeps the player and clip details in agreement.

![WebKit showing 0:04 before and 1:00 after a delayed metadata probe](remediation/lifecycle-2026-12-15/player-390.webp)

## Work and evidence

The baseline was already committed. The push of nine local commits ended at `4c4055a6` and [GitHub WebUI checks passed](https://github.com/johnwatso/SwiftBot/actions/runs/49448730118). The following changes were tested against that revision. Issue IDs come from the original audit.

| Batch | Status and rationale | Changed files and tests |
|---|---|---|
| 2 · H6 · Player and exports | Verified. Split playback feedback, duration handling, buffered seeking and encoder readiness from attachment. Respect the owning Mac’s duration and share the bounded duration cache. Clear released player references and session data. | `js/views/recordings.js`, `Tools/AdminPreview/server.js`, `streaming.test.cjs`, `stream.mp4` and `RecordingReliabilityTests.swift`. See `735e105d`. |
| 3 · Session cleanup | Verified. Some apparent retention came from test handles. Separately, deadlines outlived completed reads. `SwiftBotAPI.getJSON` now clears its timer once the body settles and also respects caller cancellation. | `js/api.js`, Overview and Recordings, `performance.cjs`, `session.test.cjs` and `webui_unit_tests.mjs`. See `7b347eef`. |
| 4 · H3, M2 · First library read | Verified. Overview no longer waits for a token and a library page just to supply a palette hint. Opening the palette shows its static hint immediately. A concurrent Recordings visit shares the read. A late count keeps the selected destination, typed query and focus. | `index.html`, `js/components/palette.js`, `js/views/recordings.js`, `recordings.test.cjs` and `performance.cjs`. See `e435dd56`. |
| 5 · M6, M7, M11 · Controls and layout | Verified. Moved shared editor sizing, checkbox contents, scope, save status and connection messages into the shared sheet. Removed a redundant switch margin and flex rule. Kept picker and prompt positioning with row layout. The remaining historical rules still serve active pages. | `base.css`, `components.css`, `design-system.css`, `refinements.css` and `webui_unit_tests.mjs`. The 29 focused checks included the gallery, Standby, pickers, keyboard and responsive layout. See `ffc8ce7a`. |
| 6 · Visual review | Verified. The six previously manual scenarios run in the existing comparison harness. Recordings waits for actual loaded rows so the new loading state cannot pass as a populated page. | `visual.cjs`, `AGENTS.md`, `AI_CONTEXT.md` and `WEBUI_DESIGN.md`. See `a129a70d`. |

## Measurements

| Measure | Before | After |
|---|---:|---:|
| Cold Overview API reads | 14 | 12 |
| Media reads during Overview startup | 2 | 0 |
| Startup scripts | 30 | 30 |
| Timeline after late probe | 4 s | 60 s |
| `attachRecordingPlayer` lines | 205 | 171 |
| Historical `refinements.css` lines | 166 | 137 |
| Total production CSS lines | 6,456 | 6,451 |
| Permanent visual states | 33 | 39 |

Counting the shell and first-party JS and CSS, production source grew by 61 lines and 1,613 bytes. The new code covers cancellation, shared reads and player recovery. All five stylesheets remain in place. No framework, exception or backend architecture change was needed.

### Investigating the earlier heap increase

The short Commands and Overview test reported a median of zero extra DOM nodes and listeners and +134,148 bytes of JavaScript heap in this run. We used separate Chromium heap snapshots to distinguish what was being retained.

- The first session experiment kept a Playwright handle to the Announcer name field. A snapshot traced detached editors through that field to DevTools. Locator waits released the handles. The repeat test checks for detached editor roots explicitly.
- During a 112-cycle Commands and Overview run, snapshots at cycles 8 and 104 showed 191 additional AbortControllers and 191 additional Error objects. The reference path led to pending timeout callbacks in Playwright’s clock. This measured temporary retention during rapid navigation. Clearing the deadlines on settlement removed that accumulation in the same experiment. The DOM node count stayed at 2,954 throughout. Browser code compilation accounted for most remaining JavaScript growth.
- A separate 32-cycle run opened and dismissed Announcer, played local media, navigated away, signed out and signed back in each time. Each logout left no active player, cached library, media token, dialog or tracked timer in the four tested views. Settled snapshots at cycles 8 and 32 had 160 listeners and zero detached roots each. They showed 48 additional text nodes and 48 more browser undo steps across 24 cycles with two sign-in fields. Heap values include browser and test instrumentation. These results do not establish a universal memory bound.

Run `SESSION_CYCLES=32 node --test session.test.cjs` in `Tools/AdminPreview/regression` to repeat the mixed session exercise. The normal suite runs four cycles. It checks cleanup and deliberately avoids a machine-dependent heap threshold.

## Regression results

| Local check | Result |
|---|---|
| `node --test Tools/AdminPreview/webui_unit_tests.mjs` | 18 passed, zero skipped |
| `npm ci` and `npm test` in `Tools/AdminPreview/regression` | 154 passed, zero skipped, including Chromium, WebKit and performance |
| `xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug -destination 'platform=macOS' -jobs 4 test` | 1,049 passed, including `AdminWebCopyTests` and the native export |
| `node Tools/AdminPreview/regression/drift.cjs 4c4055a6` and `git diff --check 4c4055a6` | Passed without adding an exception |
| `visual.cjs` and strict `compare.cjs` plus the player comparison | 160 matched captures per revision, 80 paired images |

Chromium and WebKit decoded a small synthetic H.264 fragment through the bundled Hls.js path. Tests covered two rapid forward clicks, a busy encoder returning HTTP 503, a refused seek with deliberate retry, play after seeking, original-file fallback and departure. Native Safari HLS and live remote Macs remain untested.

SwiftBot uses Apple AVFoundation for clip export. The preview now reports the native backend. An isolated Xcode test exported seconds two through six of a generated video and checked that the result was playable and four seconds long within 0.2 seconds. FFmpeg generated the small browser fixture once. Running the suite requires no FFmpeg installation. Multi-view export is outside this check.

All browser requests used the loopback preview fixture. It intercepted writes locally. No destructive request reached SwiftBot or Discord.

## Before and after

The standard comparison used the same `visual.cjs` and preview fixture on both revisions. It produced 156 Chromium captures per revision across 39 states. Four extra WebKit captures reproduced the late-probe sequence from `streaming.test.cjs`. Strict comparison matched all 160 per revision. Of these, 139 were byte-identical, four showed the corrected timeline, 14 differed by at most seven levels per colour channel, and three showed text rendering differences in the resized Expressions menu. Visual review and menu bounds checks found no layout regression.

Each of the 26 selected comparisons below places the baseline on the left and the updated page on the right. Light appears above dark.

| Screen | Desktop | Phone |
|---|---|---|
| HLS duration after the delayed probe | [1440px](remediation/lifecycle-2026-12-15/player-1440.webp) | [390px](remediation/lifecycle-2026-12-15/player-390.webp) |
| First Recordings page | [1440px](remediation/lifecycle-2026-12-15/recordings-1440.webp) | [390px](remediation/lifecycle-2026-12-15/recordings-390.webp) |
| Refused Recordings filter | [1440px](remediation/lifecycle-2026-12-15/library-error-1440.webp) | [390px](remediation/lifecycle-2026-12-15/library-error-390.webp) |
| Filtered Commands | [1440px](remediation/lifecycle-2026-12-15/commands-search-1440.webp) | [390px](remediation/lifecycle-2026-12-15/commands-search-390.webp) |
| Music link watcher | [1440px](remediation/lifecycle-2026-12-15/music-watch-1440.webp) | [390px](remediation/lifecycle-2026-12-15/music-watch-390.webp) |
| Sweep follow-up | [1440px](remediation/lifecycle-2026-12-15/follow-up-1440.webp) | [390px](remediation/lifecycle-2026-12-15/follow-up-390.webp) |
| Expired session | [1440px](remediation/lifecycle-2026-12-15/expired-1440.webp) | [390px](remediation/lifecycle-2026-12-15/expired-390.webp) |
| Game Tracker rollback | [1440px](remediation/lifecycle-2026-12-15/game-refusal-1440.webp) | [390px](remediation/lifecycle-2026-12-15/game-refusal-390.webp) |
| Development gallery | [1440px](remediation/lifecycle-2026-12-15/components-1440.webp) | [390px](remediation/lifecycle-2026-12-15/components-390.webp) |
| Lookup editor | [1440px](remediation/lifecycle-2026-12-15/wikibridge-editor-1440.webp) | [390px](remediation/lifecycle-2026-12-15/wikibridge-editor-390.webp) |
| Announcer editor | [1440px](remediation/lifecycle-2026-12-15/announcer-editor-1440.webp) | [390px](remediation/lifecycle-2026-12-15/announcer-editor-390.webp) |
| Sweep editor | [1440px](remediation/lifecycle-2026-12-15/sweep-editor-1440.webp) | [390px](remediation/lifecycle-2026-12-15/sweep-editor-390.webp) |
| Expressions menu after resizing | [1440px](remediation/lifecycle-2026-12-15/menu-resize-1440.webp) | [390px](remediation/lifecycle-2026-12-15/menu-resize-390.webp) |
