# WebUI reliability and shared components

15 December 2026 · [Remediation checklist](REMEDIATION.md) · [WebUI design rules](../WEBUI_DESIGN.md)

The biggest visible changes are in recovery. Recordings now explains when the displayed clips are stale and offers a local Retry. Game Tracker restores the saved switch state and makes a refused action available again. Commands keeps a pending save attached to the same switch during search and navigation. Aurora, the sidebar, API endpoints and the native application architecture are unchanged.

## Verification by batch

The baseline is `579a0ba5`. The verified implementation ends at `440a36d2`. The numbers below describe implementation order. The issue IDs refer to the original [audit](README.md). Paths are relative to `Sources/SwiftBot/Resources/admin/` and `Tools/AdminPreview/regression/` unless otherwise stated.

| Batch and status | Problem and change | Main files | Evidence and boundary |
|---|---|---|---|
| 1 · Verified · Session handling | The page replaced `window.fetch` and had a second way to detect expiry. `da4da0a8` routes raw and JSON requests through one transport. A late 401 from an earlier session cannot sign out its replacement. | `js/api.js`, `js/views/auth.js`, `index.html`, Commands, Patchy, Rewind and Settings | `reliability.test.cjs` and Node cover two simultaneous 401s, a delayed 401, reauthentication, non-API paths, raw bodies and a single CSRF-protected write. Sign-in uses the fixture. |
| 2 · Verified · H6, M2 | A failed filter left old clips under a new selection without an explanation. `01889caa` commits the selection only with its result, cancels superseded requests and retries the requested GET. Comments retain their draft and retry identity. | `js/views/recordings.js`, `index.html`, `recordings.test.cjs` | Refused and delayed filters, comments, playback and re-entry in both engines. Three playlist reads still need raw responses. Browser playback uses local audio. |
| 3 · Verified · Navigation | Rebuilding the Commands switch left retained listeners and could replace a pending control. `47259cf0` mounts it once and synchronises it when idle. | `js/views/commands.js`, `performance.cjs`, `reliability.test.cjs` | The same element survives typing and return navigation. A refused save rolls back after one write. The measurement covers the Overview and Commands path. |
| 4 · Verified · M4, M6, M11 | Base and component styles both specified dialog geometry. `199c6763` removes the competing rules and keeps dialog layout and the mobile breakpoint in the component sheet. | `css/base.css`, `css/components.css` | Gallery, Announcer and Lookup at 1440, 641, 640 and 390px. Horizontal rows stack at 640px. The gallery and all six feature editor comparisons preserve their layout. Child flex sizing remains in the base sheet. |
| 5 · Verified · H6, M6, M11 | Separate editor templates and mixed rendering and event code made recovery inconsistent. `1fdba7f9` and `2444b7c6` share rows, sections and switches and separate draft and player bindings. `d434d518` coordinates save and action notices after the phone capture exposed an overlap. | `js/components/dialogs.js`, `js/utils.js`, `Tools/AdminPreview/components.html`, Recordings, Lookup, Announcer, Game Tracker, Sweep, Patchy, Welcome, Commands and Automations | `reliability.test.cjs` checks repeated draft changes, keyboard toggles, Cancel, refused Check Now, recap, player and automation changes. The server refuses each test write locally. |
| 6 · Verified · Enforcement | `440a36d2` runs the performance check in the standard suite. Node checks transport ownership, shared editor templates and request semantics. | `Tools/AdminPreview/webui_unit_tests.mjs`, `package.json`, `performance.cjs`, `recordings.test.cjs`, `AGENTS.md`, `AI_CONTEXT.md`, `WEBUI_DESIGN.md` | Drift checked against `579a0ba5`. The work adds no stylesheet, visual exception or frontend dependency. Release metadata is unchanged. Remote CI was outside this local run. |

## Measurements

The existing Chromium harness now discards one warm-up and reports medians from five fresh browser contexts. It waits for Overview content, records network activity through idle, then navigates to Commands. It compares garbage-collected counters after one warm return cycle and four more Commands → Overview → Commands cycles. We ran the two revisions sequentially after the other suites finished. The baseline used the same measurement code with the new limits disabled.

| Measure | Before | After |
|---|---:|---:|
| API reads on cold Overview | 16 | 14 |
| Loaded scripts | 30 | 30 |
| Decoded script bytes, including dependencies | 1,228,887 | 1,227,506 |
| Retained DOM node delta | +124 | 0 |
| Retained JS listener delta | +4 | 0 |
| Overview timers on Commands | 0 | 0 |
| Startup JS heap in bytes | 3,452,744 | 3,452,864 |
| Retained JS heap delta in bytes | +149,952 | +138,836 |
| Time to Overview content | 126.74 ms | 119.80 ms |
| Navigation to Commands | 80.23 ms | 75.31 ms |

Removing an unused export-job list request and checking FFmpeg availability on Recordings entry saved two startup reads. The initial media library read still supplies the palette. Request counts, timers, scripts and median DOM and listener growth have automated limits. Timing and heap values vary with load. The positive heap delta warrants longer sessions before drawing conclusions about memory use.

| Production source | Before | After |
|---|---:|---:|
| First-party `fetch` call sites | 26 | 1 |
| CSS lines across the five sheets | 6,518 | 6,456 |
| `index.html` plus first-party JS and CSS lines | 22,419 | 22,340 |
| Same source in bytes | 1,225,706 | 1,221,728 |
| `renderRecordingsView` lines | 432 | 45 |
| `renderGameTrackerView` lines | 293 | 110 |
| `renderWikiSourceEditor` lines | 207 | 120 |
| `renderAnnouncerEditor` lines | 204 | 142 |

Function lengths show where responsibilities moved. The overall production reduction was 79 lines. The media player still has a substantial attachment routine that handles streaming, seeking, fallback and cleanup. Further extraction should include representative HLS and export fixtures.

## Regression results

| Check | Result |
|---|---|
| Node contracts and drift | 16 of 16 passed with `node --test Tools/AdminPreview/webui_unit_tests.mjs`. `node drift.cjs 579a0ba5` and `git diff --check 579a0ba5` passed. |
| Browser regression and performance | 145 of 145 passed across the suite, with zero skipped. The final run used `node --test --test-concurrency=2 *.test.cjs performance.cjs` after `npm ci`. Chromium and WebKit cover interactions. Chromium supplies the resource counters. |
| Native app | 1,048 of 1,048 passed with `xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug -destination 'platform=macOS' -jobs 4 test`. |
| Visual review | 39 states in two appearances at both widths. Strict comparison produced 78 paired images. |

The browser tests run on a loopback preview server. The fixture blocks outside traffic and answers every non-GET request locally. No real SwiftBot, Discord, identity provider or media service received a browser test mutation. Native tests include `AdminWebCopyTests` for bundle packaging.

## Before and after

Each link opens a paired image. Before is on the left and after on the right, with light above dark. Chromium captured the same fixture data, clock and viewports at 1440 × 940 and 390 × 844. `visual.cjs` supplied 33 states. Six extra fixture scenarios covered search, expiry, two failures and the two additional editor switches. `compare.cjs` ran in strict mode.

Strict comparison matched all 156 captures per revision. Of these, 127 were byte-identical. Eight showed the two intended failure-state changes. Eighteen differed by at most seven levels on an 8-bit colour channel. The other three showed text rendering differences inside the resized Expressions menu. Manual comparison and the browser bounds tests confirmed its placement. The music preview and resize cases were recaptured on both revisions after image decoding to remove asynchronous artwork differences. The index includes 32 selected comparisons.

### Recordings after a refused date filter

Select Last 7 days with the library already loaded and refuse the next media GET with HTTP 503. The original page raised an unhandled “Media library unavailable” error in the baseline harness. The new page marks the old results as stale and lets the user retry without repeating a write.

![Recordings filter failure on a phone](remediation/reliability-2026-12-15/library-error-390.webp)

### Game Tracker after two refused actions

Enable polling in the fixture, refuse Check Now, then use Space on the first player switch and refuse that save too. The baseline left the check disabled and the player visually off. The new page restores both controls. Only the latest notice appears. “Fixture refused” is the test server’s response.

![Game Tracker recovery on desktop](remediation/reliability-2026-12-15/game-refusal-1440.webp)

### Comparison index

| Screen or action | Desktop | Phone |
|---|---|---|
| Component gallery | [1440px](remediation/reliability-2026-12-15/components-1440.webp) | [390px](remediation/reliability-2026-12-15/components-390.webp) |
| Commands search | [1440px](remediation/reliability-2026-12-15/commands-search-1440.webp) | [390px](remediation/reliability-2026-12-15/commands-search-390.webp) |
| Expired session | [1440px](remediation/reliability-2026-12-15/expired-1440.webp) | [390px](remediation/reliability-2026-12-15/expired-390.webp) |
| Recordings library | [1440px](remediation/reliability-2026-12-15/recordings-1440.webp) | [390px](remediation/reliability-2026-12-15/recordings-390.webp) |
| Refused date filter | [1440px](remediation/reliability-2026-12-15/library-error-1440.webp) | [390px](remediation/reliability-2026-12-15/library-error-390.webp) |
| Refused check and player switch | [1440px](remediation/reliability-2026-12-15/game-refusal-1440.webp) | [390px](remediation/reliability-2026-12-15/game-refusal-390.webp) |
| Game Tracker player | [1440px](remediation/reliability-2026-12-15/gametracker-editor-1440.webp) | [390px](remediation/reliability-2026-12-15/gametracker-editor-390.webp) |
| Lookup source | [1440px](remediation/reliability-2026-12-15/wikibridge-editor-1440.webp) | [390px](remediation/reliability-2026-12-15/wikibridge-editor-390.webp) |
| Announcer | [1440px](remediation/reliability-2026-12-15/announcer-editor-1440.webp) | [390px](remediation/reliability-2026-12-15/announcer-editor-390.webp) |
| Patchy | [1440px](remediation/reliability-2026-12-15/patchy-editor-1440.webp) | [390px](remediation/reliability-2026-12-15/patchy-editor-390.webp) |
| Sweep | [1440px](remediation/reliability-2026-12-15/sweep-editor-1440.webp) | [390px](remediation/reliability-2026-12-15/sweep-editor-390.webp) |
| Welcome | [1440px](remediation/reliability-2026-12-15/welcome-editor-1440.webp) | [390px](remediation/reliability-2026-12-15/welcome-editor-390.webp) |
| Music link watcher | [1440px](remediation/reliability-2026-12-15/music-watch-1440.webp) | [390px](remediation/reliability-2026-12-15/music-watch-390.webp) |
| Automations follow-up | [1440px](remediation/reliability-2026-12-15/follow-up-1440.webp) | [390px](remediation/reliability-2026-12-15/follow-up-390.webp) |
| Rule validation | [1440px](remediation/reliability-2026-12-15/validate-1440.webp) | [390px](remediation/reliability-2026-12-15/validate-390.webp) |
| Expressions menu after resize | [1440px](remediation/reliability-2026-12-15/menu-resize-1440.webp) | [390px](remediation/reliability-2026-12-15/menu-resize-390.webp) |
