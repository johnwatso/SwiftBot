# SwiftBot WebUI · Workflow remediation

15 December 2026 · [Follow-up audit](FOLLOW-UP-2026-12-15.md) · [Original checklist](REMEDIATION.md) · [Design guide](../WEBUI_DESIGN.md)

The ten findings concerned what happens after someone clicks, types, waits or navigates away. The work keeps Aurora, the existing sidebar, all five stylesheets, the backend and the development gallery. The most consequential changes prevent old confirmations from crossing pages and prevent Retry from repeating an accepted deletion.

## Review the changes

Each comparison puts **before on the left** and **after on the right**, with Light above Dark. Open a link for full size. Chromium captured the previous revision `9d090ed` and the implementation at `5e49e24` at 1440 × 940 and 390 × 844, with an extra 320 × 844 case for Events. The automated checks also used WebKit. Screenshots show the visible outcome. The linked tests check the focus, history, payloads and request counts.

The shell is [index.html](../../Sources/SwiftBot/Resources/admin/index.html). Script names below refer to the [shared components](../../Sources/SwiftBot/Resources/admin/js/components/) or [view scripts](../../Sources/SwiftBot/Resources/admin/js/views/). The preview uses [components.html](../../Tools/AdminPreview/components.html).

### 1 · Confirmation safety

![The blank retry dialog now explains that Discord may receive a duplicate post and defaults to Cancel.](remediation/2026-12-15/h01-390.webp)

#### H01 · Rank delivery · Verified

The three prompts were blank and focused OK. Review now names the decision and explains the risk of duplicated or suppressed posts. Cancel receives focus.

[Regression check](../../Tools/AdminPreview/regression/workflows.test.cjs#L18) · All three choices reject Escape and Enter on Cancel. Explicit approval sends the reviewed nonce and resolution once.

Changed `index.html`, `dialogs.js`. [Desktop](remediation/2026-12-15/h01-1440.webp) · [Phone](remediation/2026-12-15/h01-390.webp)

#### H02 · Leaving an editor · Verified

Back could leave a Vault deletion live on Commands. Changing destinations now cancels the nested question, dismisses the draft and disconnects the old controls.

[Regression check](../../Tools/AdminPreview/regression/workflows.test.cjs#L52) · Back and Forward restore the destination without a live action. A delayed write cannot close the next editor.

Changed `index.html`, `dialogs.js`. [Desktop](remediation/2026-12-15/h02-1440.webp) · [Phone](remediation/2026-12-15/h02-390.webp)

Navigation follows Cancel for unsaved work. It does not undo a request already accepted by SwiftBot. [Delayed completion test](../../Tools/AdminPreview/regression/workflows.test.cjs#L105)

### 2 · Writes and fresh data

#### H03 · Delete and refresh · Verified

A refusal used to leave an apparently idle form. Six editors now lock pending actions, announce refusals in context and remove an accepted deletion from the cache before refreshing.

[Regression check](../../Tools/AdminPreview/regression/workflows.test.cjs#L82) · Automations, Game Tracker, Announcer, Patchy, Lookup and Sweep retain refused drafts. On a failed follow-up GET the row stays gone. Retry issues only a GET.

Changed `dialogs.js`, `index.html`, `sweep.js`. [Desktop](remediation/2026-12-15/h03-1440.webp) · [Phone](remediation/2026-12-15/h03-390.webp)

[Accepted deletion and failed read](../../Tools/AdminPreview/regression/workflows.test.cjs#L131) · Pending controls · [Desktop](remediation/2026-12-15/h03-pending-1440.webp) · [Phone](remediation/2026-12-15/h03-pending-390.webp)

#### H04 · All automations · Verified

All could reopen an obsolete rule. It now resolves a row by category and ID, updates the accepted draft immediately and reconciles the list and counts after refresh.

[Regression check](../../Tools/AdminPreview/regression/workflows.test.cjs#L163) · Rename, reopen, create and delete without leaving All. Search and type filter survive. The first voice rule now reads “Updated voice rule”.

Changed `automations-hub.js`, `index.html`. [Desktop](remediation/2026-12-15/h04-1440.webp) · [Phone](remediation/2026-12-15/h04-390.webp)

### 3 · Recoverable reads

#### H05 · Analytics period · Verified

A slow 30-day response could replace the chart under a selected year. The Analytics request channel now supersedes older reads. It commits the period, figures and stored preference together.

[Regression check](../../Tools/AdminPreview/regression/workflows.test.cjs#L209) · Release 30 days after 365 days. The year stays selected with 12 months of data. A refused change leaves the old period labelled and Retry loads 30 days.

Changed `analytics.js`, `index.html`, `components.css`. [Desktop](remediation/2026-12-15/h05-1440.webp) · [Phone](remediation/2026-12-15/h05-390.webp)

#### H06 · Rewind and Replay · Verified

Rendering used to start requests whenever data was missing. Entry, selection and Retry now own the reads. A failed read settles with a local notice, and a successful empty result has its own message.

[Regression check](../../Tools/AdminPreview/regression/workflows.test.cjs#L246) · Refuse archive and Replay separately. The failed Replay stops after one attempt. Retry reads once, leaving aborts pending work, and closing a story returns focus to Play.

Changed `rewind.js`, `index.html`, `components.css`. [Desktop](remediation/2026-12-15/h06-1440.webp) · [Phone](remediation/2026-12-15/h06-390.webp)

Replay after refusal · [Desktop](remediation/2026-12-15/h06-replay-1440.webp) · [Phone](remediation/2026-12-15/h06-replay-390.webp). The baseline made a sixth attempt after five refused responses. The fixture stopped it. The revised screen made one request and waited for Retry.

### 4 · Navigation and keyboard use

#### M01 · Page position · Verified

Commands inherited the scroll offset from Settings. A single pass selects the visible page and resets the content scroller only when the destination changes.

[Regression check](../../Tools/AdminPreview/regression/workflows.test.cjs#L286) · Scroll Settings, then use sidebar, drawer, palette and Back. Verify the heading and one visible page. The phone path already opened at the top and remains a control.

Changed `index.html`. [Desktop](remediation/2026-12-15/m01-1440.webp) · [Phone](remediation/2026-12-15/m01-390.webp)

#### M02 · Hub history · Verified

Events could sit outside the strip. The selected tab now scrolls into view within the strip. All has its own `#automations/all` URL. Rules keeps `#automations`.

[Regression check](../../Tools/AdminPreview/regression/workflows.test.cjs#L320) · At 320 and 390 px the active tab fits on direct entry, reload, Back and Forward. Desktop is a control.

Changed `index.html`, `automations-hub.js`. [Desktop](remediation/2026-12-15/m02-1440.webp) · [Phone](remediation/2026-12-15/m02-390.webp)

[Events at 320 px](remediation/2026-12-15/m02-320.webp) · [All destinations through history](../../Tools/AdminPreview/regression/workflows.test.cjs#L461)

#### M03 · Keyboard choices · Verified

Welcome and Game Tracker now use named radio groups and the shared choice keys. Activity updates its existing chips so focus survives a filter change.

[Regression check](../../Tools/AdminPreview/regression/workflows.test.cjs#L355) · Consecutive arrows, Home, End and click keep the selected radio focused with one tab stop. Space on an Activity chip survives a refresh and toggles again.

Changed `index.html`, `activity.js`. [Desktop](remediation/2026-12-15/m03-1440.webp) · [Phone](remediation/2026-12-15/m03-390.webp)

Game Tracker · [Desktop](remediation/2026-12-15/m03-game-1440.webp) · [Phone](remediation/2026-12-15/m03-game-390.webp)

Activity · [Desktop](remediation/2026-12-15/m03-activity-1440.webp) · [Phone](remediation/2026-12-15/m03-activity-390.webp)

### 5 · Validation and feedback

#### M04 · Editor feedback · Verified

Nine native alerts interrupted the task. The editor now uses inline validation or a live hint. A refused Save preserves the entered values and allows another attempt.

[Regression check](../../Tools/AdminPreview/regression/workflows.test.cjs#L393) · Invalid automation names focus the field. Five forms block invalid saves while typing. All eight save flows handle 503 locally. The gallery simulates a refusal followed by success.

Changed `dialogs.js`, `index.html`, `sweep.js`, `components.html`. [Desktop](remediation/2026-12-15/m04-1440.webp) · [Phone](remediation/2026-12-15/m04-390.webp)

The baseline image shows the editor after dismissing the native prompt. The other seven editors tested alongside Automations were Game Tracker, Lookup, Patchy, Sweep, user timezones, Announcer and Welcome. Announcer and Welcome retain their existing input rules. [Gallery interaction](../../Tools/AdminPreview/regression/workflows.test.cjs#L447)

## Maintenance impact

| Measure inside `index.html` | Before | After |
|---|---:|---:|
| Shell lines | 12,559 | 11,484 |
| Literal hide calls in `selectView` | 117 | 0 |
| Listener registrations | 338 | 310 |
| Direct fetch expressions | 38 | 31 |

Some of this reduction comes from moving code into [Analytics](../../Sources/SwiftBot/Resources/admin/js/views/analytics.js) and [Rewind](../../Sources/SwiftBot/Resources/admin/js/views/rewind.js). The duplicated visibility branches and placeholder objects were removed. The [shared dialog component](../../Sources/SwiftBot/Resources/admin/js/components/dialogs.js) separates a refused write from a failed refresh. Chart geometry now uses the existing component stylesheet. No design exceptions were added.

[AI context](../AI_CONTEXT.md), [agent rules](../../AGENTS.md) and the design guide describe where future changes belong. [AdminWebCopyTests](../../Tests/SwiftBotTests/AdminWebCopyTests.swift) checks that the app bundles and serves both view scripts. The gallery and peer comparisons below show default appearances. Use the workflow comparisons above for the changed interactions.

- Component gallery · [Desktop](remediation/2026-12-15/components-1440.webp) · [Phone](remediation/2026-12-15/components-390.webp)
- Rules · [Desktop](remediation/2026-12-15/automations-1440.webp) · [Phone](remediation/2026-12-15/automations-390.webp)
- Preferences · [Desktop](remediation/2026-12-15/userprefs-1440.webp) · [Phone](remediation/2026-12-15/userprefs-390.webp)
- Analytics · [Desktop](remediation/2026-12-15/analytics-1440.webp) · [Phone](remediation/2026-12-15/analytics-390.webp)
- Rewind · [Desktop](remediation/2026-12-15/rewind-1440.webp) · [Phone](remediation/2026-12-15/rewind-390.webp)

## Verification record

The [isolated fixture](../../Tools/AdminPreview/regression/fixture.cjs) launches a private loopback preview with fixed time and sample data. All non-GET requests were fulfilled locally. No test sent a destructive fixture request to a SwiftBot instance. The gallery simulates its editor responses without network calls.

| Check | Result |
|---|---|
| `node --test Tools/AdminPreview/webui_unit_tests.mjs` | 10 passed, including the design drift guard |
| `npm test` in `Tools/AdminPreview/regression` | 64 passed, none skipped. The 28 new checks run 14 workflow scenarios in Chromium and WebKit. |
| `xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug -destination 'platform=macOS' test` | 1,043 passed on the final run, including the WebUI bundle and serving checks |
| Visual capture and strict comparison | 190 images on each revision. All 95 comparisons have both appearances. The report retains 39 comparisons covering the ten findings, gallery and peer screens. |
| `git diff --check` | Passed |

The 132 standard images per revision came from [visual.cjs](../../Tools/AdminPreview/regression/visual.cjs). Another 58 captured the workflow states described above against the same fixture. [compare.cjs](../../Tools/AdminPreview/regression/compare.cjs) found 73 changed image files. Of those, 54 were workflow scenarios. The 19 standard differences included 16 with no RGB channel change above 12 on a 0–255 scale. The others were localised to the returned Rules tab strip and the resized Expressions menu. The browser suite checks that the menu stays within the viewport and keeps focus.

The original reduced-motion test caught a focus loss while revisiting Rewind. A cached Play button could be replaced during the new read. The view now waits for fresh data before exposing Play and restores focus to the current opener when closing a story.

The first full Xcode run passed. An intermediate run reported one failure in [RewindTests.testBackupExclusionChangesAreVisibleWithinOneActorTurn](../../Tests/SwiftBotTests/RewindTests.swift#L573). The last backup flag read true after being set to false. The complete rerun passed without changing that test or the native store. The same test passed 10 consecutive isolated iterations with `xcodebuild test-without-building`. The cause of the intermittent failure remains unconfirmed.

Follow-up testing reproduced the backup flag issue. See the [maintenance report](MAINTENANCE-2026-12-15.md#native-backup-flag) for the fix, stress results and limitations.

### Limits

Browser checks use emulated viewports and synthetic responses. They do not establish real-device or screen-reader compatibility, Discord delivery, server persistence or behaviour under live permissions. A lost response can leave a write outcome uncertain. The interface does not automatically resend such a request. The browser tests cover the named workflows and do not certify every modal or media transport in the app.
