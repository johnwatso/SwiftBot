# SwiftBot WebUI maintenance and verification

15 December 2026 · Baseline `60bdc1b` · [Original checklist](REMEDIATION.md) · [Workflow audit](IMPLEMENTATION-2026-12-15.md) · [Component guide](../WEBUI_DESIGN.md)

The dashboard now skips the hidden animation tree and two redundant API requests. Announcer and Patchy share one keyboard-accessible colour control. A refused request no longer leaves Connect or Refresh disabled. The existing Aurora appearance, navigation groups and server endpoints remain in place.

## What changed and why

| Area and original audit references | Implementation | Verification |
|---|---|---|
| M5, M7 · Layout and tokens | `902d52f` removed the hidden stream and resize builder in `index.html`, retained artwork on sign-in and consolidated sidebar, hub and chart rules in `base.css`, `components.css` and `refinements.css`. | Logout restores artwork. The signed-in DOM has no stream or symbol children. Reflow, status contrast, hub geometry and gallery tests passed. |
| M6, M7, M03 · Editor controls and gallery | `7b1c0b8` moved the existing colour choice into `design-system.css`. `js/utils.js` supplies `bindRadioChoices` to both editors and `Tools/AdminPreview/components.html`. Patchy updates the draft in place. | Both engines exercised End and ArrowRight, checked a single tab stop, a visible ring and retained text, and inspected a custom hex value in the intercepted Save body. |
| Ownership and packaging | `76cce3c` moved controllers, data and reads to `js/views/announcer.js`, `patchy.js`, `welcome.js` and `wikibridge.js`. `AdminWebCopyTests.swift` checks the bundled scripts. `fbeecb0` updated `WikiLookupTests.swift` to verify all six names and endpoint pairs in the script the shell loads. | Node checks each view script loads once. Native parity tests initially caught six missing matches when the check still searched the shell. The updated check also verifies the script reference. |
| H6, H05 · Reads and lifecycle | `00f1bf7` reuses the first Overview and Announcer reads, defers analytics until needed, removes a no-op loader and 19 repeated renders in the shell and feature scripts including Sweep. `js/lifecycle.js` drops completed timeouts. | Verified startup and re-entry requests for the relevant routes, with no writes. Reconnect cancels its delayed refresh on navigation. |
| H6 · Alert ordering | The first comparison exposed missing Patchy and Sweep alerts when Overview finished first. `fc9f6a2` updates the health panel after all startup reads settle. | The regression deliberately holds both services until the first command alert appears. It failed before the fix. All four final Overview PNGs match the baseline byte for byte. |
| M04 · Error recovery | `00f1bf7` retains the initiating control across an asynchronous action in Announcer and Welcome Flow. A late invite result cannot replace a newer editor. | Both buttons previously stayed disabled on a fixture 503. Both engines now allow deliberate retry and preserve the invite draft. |
| Enforcement | `524a766` extends `drift.cjs` and `webui_unit_tests.mjs` to cover choice and swatch variants. It caught a duplicate focus rule, now removed. | The guard passed against the original baseline. No exception, extra stylesheet or framework was introduced. |

Paths above are relative to [the admin resources](../../Sources/SwiftBot/Resources/admin/) or [the regression suite](../../Tools/AdminPreview/regression/). The new scenarios live in [maintenance.test.cjs](../../Tools/AdminPreview/regression/maintenance.test.cjs). Existing issue IDs identify related coverage from the two audits.

## Measured debt

| Measure | Before | After |
|---|---:|---:|
| Shell lines | 11,484 | 9,213 |
| Shell plus first-party scripts, bytes | 997,521 | 996,484 |
| Feature scripts | 8 | 12 |
| CSS lines across five sheets | 7,177 | 7,024 |
| `!important` declarations | 25 | 9 |
| `!important` in `refinements.css` | 11 | 0 |
| Direct `fetch(` occurrences in shell and scripts | 36 | 32 |
| Tab stops per Announcer icon or colour group | 7 | 1 |
| Overview API GETs | 19 | 17 |
| Overview DOM elements | 8,250 | 998 |
| JS heap after garbage collection | 3,839,212 bytes | 3,487,000 bytes |
| Navigation start to weekly metrics visible | 195.0 ms | 125.3 ms |
| Synchronous resize handler work per event | 24.8 ms | Below timer resolution |
| Click Commands to visible controls | 87.7 ms | 86.8 ms |
| Overview timers remaining after navigation | 0 | 0 |

Most of the shell reduction is code relocation. Loading four additional classic scripts adds four static asset requests to a cold visit. The API counts only include GETs under `/api/`. The byte counts exclude vendor assets, CSS and HTTP headers.

[Performance probe](../../Tools/AdminPreview/regression/performance.cjs) · Run `node --test performance.cjs` in the regression folder. The same script ran sequentially on an isolated baseline archive and the updated checkout on this Mac. Each result is the median of five fresh Chromium pages after one warm-up, using the 1440 px fixture. Startup and navigation include automation time. The heap measure excludes native memory. Resize reports synchronous work averaged over five synthetic events and excludes painting. The browser returned zero for the new median, which is below the measurement resolution. Treat timings as local observations. The most reliable differences are two fewer API reads and roughly 88% fewer elements.

## Visual review

Before is on the left and after on the right. Light appears above dark. Chromium used the fixed preview clock, reduced motion and 1440 × 940 and 390 × 844 viewports. The comparison covered 148 PNGs per revision, comprising 132 standard [visual captures](../../Tools/AdminPreview/regression/visual.cjs) and 16 supplementary views of sign-in, the two colour fields and the gallery. [Strict pairing](../../Tools/AdminPreview/regression/compare.cjs) produced all 74 comparisons. Selected pairs are retained below.

The comparison flagged 40 changed PNGs. Seventeen had no RGB channel change above 12 levels. The remaining 23 showed the editor and gallery changes, plus three resized menu captures with small text rasterisation differences. Menu bounds, focus and actions passed interactive checks. The gallery now shows the same radio buttons that ship in the editors.

![Announcer colours on a phone before and after](remediation/maintenance-2026-12-15/announcer-editor-390.webp)

| Screen | Desktop | Phone |
|---|---|---|
| Overview and late alerts | [1440 px](remediation/maintenance-2026-12-15/overview-1440.webp) | [390 px](remediation/maintenance-2026-12-15/overview-390.webp) |
| Sign-in | [1440 px](remediation/maintenance-2026-12-15/sign-in-1440.webp) | [390 px](remediation/maintenance-2026-12-15/sign-in-390.webp) |
| Activity | [1440 px](remediation/maintenance-2026-12-15/activity-1440.webp) | [390 px](remediation/maintenance-2026-12-15/activity-390.webp) |
| Analytics | [1440 px](remediation/maintenance-2026-12-15/analytics-1440.webp) | [390 px](remediation/maintenance-2026-12-15/analytics-390.webp) |
| Automations hub | [1440 px](remediation/maintenance-2026-12-15/automations-1440.webp) | [390 px](remediation/maintenance-2026-12-15/automations-390.webp) |
| Announcer editor | [1440 px](remediation/maintenance-2026-12-15/announcer-editor-1440.webp) | [390 px](remediation/maintenance-2026-12-15/announcer-editor-390.webp) |
| Patchy colour field | [1440 px](remediation/maintenance-2026-12-15/patchy-color-1440.webp) | [390 px](remediation/maintenance-2026-12-15/patchy-color-390.webp) |
| Component gallery choices | [1440 px](remediation/maintenance-2026-12-15/gallery-choices-1440.webp) | [390 px](remediation/maintenance-2026-12-15/gallery-choices-390.webp) |
| Welcome Flow editor | [1440 px](remediation/maintenance-2026-12-15/welcome-editor-1440.webp) | [390 px](remediation/maintenance-2026-12-15/welcome-editor-390.webp) |
| Lookup editor | [1440 px](remediation/maintenance-2026-12-15/wikibridge-editor-1440.webp) | [390 px](remediation/maintenance-2026-12-15/wikibridge-editor-390.webp) |
| Sweep | [1440 px](remediation/maintenance-2026-12-15/sweep-1440.webp) | [390 px](remediation/maintenance-2026-12-15/sweep-390.webp) |
| Expressions menu after resize | [1440 px](remediation/maintenance-2026-12-15/menu-resize-1440.webp) | [390 px](remediation/maintenance-2026-12-15/menu-resize-390.webp) |

## Native backup flag

**Superseded.** The [native follow-up](SURFACES-2026-12-15.md#native-follow-up) replaced the timing workaround described below after a later readback failed.

The backup exclusion flag in [RewindStore.swift](../../Sources/SwiftBot/Services/RewindStore.swift) sometimes read back incorrectly during rapid changes. A temporary-directory probe saw 238 mismatches in 8,000 writes with no thrown errors. Reading through a fresh URL alone still reproduced the discrepancy. The exact macOS cause remains unconfirmed.

`b3248ff` began verifying writes and added two [Rewind tests](../../Tests/SwiftBotTests/RewindTests.swift). During a full run, the first retry limit was exhausted once. A longer retry window passed the suite but a separate stress test caught two reversions after an apparent success. `0a00582` requires two matching uncached reads separated in time. An error or exhausted retry budget produces a log entry and returns `false`.

The synchronous store actor keeps rapid changes ordered. It requests 4 ms of sleep on a normal write and up to 124 ms over all five attempts, excluding I/O and scheduling. This work runs at startup or when the preference changes. Other work on that actor can wait during verification. The app currently logs persistent failures without displaying a new settings message.

The focused Debug run executed 39 Rewind tests. For the repeat run, use `test-without-building` on the same build with `-test-iterations 50` and both `-only-testing:SwiftBotTests/RewindTests/testBackupExclusionChangesAreVisibleWithinOneActorTurn` and `-only-testing:SwiftBotTests/RewindTests/testBackupExclusionRapidChangesReachTheDirectory`.

## Validation and limits

| Check | Outcome |
|---|---|
| `node --test Tools/AdminPreview/webui_unit_tests.mjs` | 12 passed |
| `node Tools/AdminPreview/regression/drift.cjs 60bdc1b` | Passed with no exceptions added |
| `npm ci` and `npm test` in `Tools/AdminPreview/regression` | 74 passed across Chromium and WebKit, including 10 maintenance cases |
| `visual.cjs` and `STRICT_VISUAL=1` with `compare.cjs` | 74 paired comparisons, no missing views |
| Debug `xcodebuild test` on macOS for the SwiftBot project and scheme | 1,045 passed, including all 11 AdminWebCopyTests |
| Two Rewind toggle tests run 50 times each | 100 passed, covering 3,400 changes across the two tests |

The fixtures answered every non-GET request locally. No destructive requests were forwarded to a real SwiftBot. Axe found no violations under the selected WCAG A and AA tags in the Announcer, Patchy, Lookup and Welcome editors at 390 px in Chromium. Keyboard testing found the original seven-stop groups even when the automated scan was clean. Physical devices, VoiceOver and real Time Machine backups were outside this run.

## Remaining work at this checkpoint

The [next pass](VIEWS-2026-12-15.md) removed the nine remaining priority declarations and extracted Recordings and Game Tracker.

- The five stylesheets contained nine `!important` declarations across `base.css` and `components.css`.
- At this checkpoint the shell still owned Recordings, Game Tracker and parts of Automations. The current classic scripts share global scope.
- Keep authentication, media streaming and error-specific requests under separate review. The remaining direct calls have different response formats and session behaviour.
