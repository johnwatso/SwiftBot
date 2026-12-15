# WebUI audit remediation checklist

**Maintenance mode since 15 December 2026.** Follow the [change workflow](../WEBUI_DESIGN.md#11-enforcement--change-workflow). When a finding recurs, update its original ID with the reproduction, affected files, test results and remaining limits. The coverage gaps below are reference points for future work.

[Playback, session and startup verification](LIFECYCLE-2026-12-15.md) covers H3, H6, M2, M6, M7 and M11. It replaces the earlier notes about eager library loading, FFmpeg, editor sizing and the limits of the navigation test. The final local runs passed 18 Node tests, 154 browser and performance checks, and 1,049 Xcode tests. The report includes the streaming failure reproduction, native export test, heap measurements and 26 paired screenshots.

[WebUI reliability and shared components](RELIABILITY-2026-12-15.md) records the preceding work on H6, M2, M4, M6 and M11, including failed filters, session expiry, Game Tracker rollback, editor reuse, repeat navigation and automated checks. It supersedes the older transport, dialog and controller notes. The final runs passed 16 Node tests, 145 browser and performance checks, and 1,048 Xcode tests. The report includes 32 before-and-after comparisons.

[Overview, authentication and member follow-up](SURFACES-2026-12-15.md) covers H4, H6, M2, M4 and M7, with the controller changes, browser evidence and limits. It supersedes the earlier notes on inline ownership and sign-in behaviour. The report includes 36 before-and-after comparisons. The final runs passed 126 browser, 14 Node and 1,045 Xcode tests. The [native follow-up](SURFACES-2026-12-15.md#native-follow-up) covers the voice startup and Rewind backup fixes, with 90 voice and 300 backup test executions.

[Shell and feature ownership](SHELL-2026-12-15.md) records the six verified batches, tests, remaining risks and paired screenshots for H2, H6, M11 and the follow-up audit’s M01, M02 and M04. The final suite passed all 106 browser, 14 Node and 1,045 Xcode tests. The report includes 42 before-and-after comparisons.

[Recordings, Game Tracker and CSS follow-up](VIEWS-2026-12-15.md) records the M11 and M04 checks, playback and search recovery, and the zero-override baseline.

[15 December maintenance verification](MAINTENANCE-2026-12-15.md) updates the remaining debt below, including M7, editor consistency and browser coverage.

[15 December workflow audit and implementation checklist, H01–H06 and M01–M04](IMPLEMENTATION-2026-12-15.md) includes the reasons for each change, regression coverage and paired screenshots. The original issue IDs below refer to the earlier design audit.

**14–15 December 2026** · Batch 1 committed to `main` as `4909bae` (from [7d99c0e](https://github.com/johnwatso/SwiftBot/tree/7d99c0e)); batch 2 follows it · Plan: [audit](README.md) · Rules: [WEBUI_DESIGN.md](../WEBUI_DESIGN.md) §8–11

Status meanings: **Verified** means the rendered interface or interaction was checked in a browser and a regression test now covers it. **Partial** means the main defect is fixed and verified but part of the audit's treatment is still open (see Limitations). **Open** means not started. No issue is marked Verified on a source change alone.

Every browser check runs against `Tools/AdminPreview` on a private loopback port with a fixed clock. The fixture answers every non-GET request locally (`regression/fixture.cjs`), so no destructive request reached a real SwiftBot.

Source paths are relative to `Sources/SwiftBot/Resources/admin/` unless stated. Tests are in `Tools/AdminPreview/regression/` unless stated.

## System motion and Preferences

**M11 · Verified follow-up, 15 December 2026.** Removed the legacy System, On and Off selector from `js/views/preferences.js`. It could override a device’s accessibility choice while some CSS rules still followed the system. `index.html` and `css/design-system.css` now read the system media query directly. Removed the duplicate dialog rule from `css/components.css`. Old account values are ignored immediately and disappear on the next preference save or reset.

`visibility.test.cjs` checks both conflicting legacy values in Chromium and WebKit. It verifies density keyboard navigation, preservation of other preferences, focus during a system change, normal and reduced animation, dialog transitions, switch size and sign-in artwork. The preview emulates the system setting. No real account was modified.

All 88 browser tests, 12 Node tests, 1,045 Xcode tests and the drift check passed. The comparison used 136 captures per revision. These selected pairs show the previous version on the left and the new version on the right, with light above dark. Preferences is scrolled to the Start page control so the removed section is visible on phones.

| View | Desktop | Phone |
|---|---|---|
| Preferences at Start page | [1440 px](remediation/preferences-2026-12-15/preferences-1440.webp) | [390 px](remediation/preferences-2026-12-15/preferences-390.webp) |
| Component gallery | [1440 px](remediation/preferences-2026-12-15/components-1440.webp) | [390 px](remediation/preferences-2026-12-15/components-390.webp) |
| Settings | [1440 px](remediation/preferences-2026-12-15/settings-1440.webp) | [390 px](remediation/preferences-2026-12-15/settings-390.webp) |
| Announcer dialog | [1440 px](remediation/preferences-2026-12-15/announcer-editor-1440.webp) | [390 px](remediation/preferences-2026-12-15/announcer-editor-390.webp) |

## Follow-up on 15 December 2026

Compared the working tree with Claude’s handoff at `3e27b8f`. The six Chromium and WebKit transition checks failed before the fixes and passed afterwards. Each comparison shows the earlier version on the left and the updated version on the right, with Light above Dark.

| Issue and interaction | Desktop | Phone |
|---|---|---|
| H1 · Resize while the menu is open | [1440](remediation/follow-up/menu-resize-1440.webp) | [390](remediation/follow-up/menu-resize-390.webp) |
| H2 · Events → All → Rules | [1440](remediation/follow-up/rules-return-1440.webp) | [390](remediation/follow-up/rules-return-390.webp) |
| H6 · Failed All read → Rules | [1440](remediation/follow-up/rules-recovery-1440.webp) | [390](remediation/follow-up/rules-recovery-390.webp) |
| M7 · Settings | [1440](remediation/follow-up/settings-1440.webp) | [390](remediation/follow-up/settings-390.webp) |
| M7 · Overview | [1440](remediation/follow-up/overview-1440.webp) | [390](remediation/follow-up/overview-390.webp) |
| M6/M7 · Gallery | [1440](remediation/follow-up/components-1440.webp) | [390](remediation/follow-up/components-390.webp) |
| M7 · Expressions | [1440](remediation/follow-up/expressions-1440.webp) | [390](remediation/follow-up/expressions-390.webp) |

### Follow-up validation

- All 10 Node contracts and the drift comparison with `3e27b8f` passed. The push comparison against `044726a` also passed with one documented exception for the shared failed-command title from `0b3c12a`. See [desktop](remediation/follow-up/activity-1440.webp) and [phone](remediation/follow-up/activity-390.webp) comparisons against that remote base.
- All 36 browser tests passed. The suite includes Chromium and WebKit, C1/H9 request capture and refusal, keyboard navigation, focus, responsive layout, accessibility, read recovery and Standby. The M7 checks sample Ready and Duplicate against rendered backgrounds in Light and Dark at 1440 and 390 px and require 4.5:1 contrast.
- The two local capture runs produced 132 screenshots each and 66 paired comparisons. 58 PNGs differed byte-for-byte, including the three corrected transitions, the Analytics section gap, status colours and small rasterisation differences. The table contains selected review evidence.
- The final full Debug macOS run passed all 1,043 tests, including `AdminWebCopyTests`. The initial failure in `AutomationTemplateCatalogTests.testEveryTemplateValidates` also occurred at `3e27b8f`. The test now selects a moderator channel on a copy of the disabled `mod-keyword-alert` draft, as the editor requires. `testModeratorAlertRequiresExplicitDestination` verifies that both enabled and disabled rules reject missing, empty and whitespace-only destinations. Only the catalog documentation in `Sources/SwiftBot/Models/AutomationTemplates.swift` and the tests in `Tests/SwiftBotTests/AutomationTemplateCatalogTests.swift` changed for this fix. Production validation and delivery behaviour are unchanged.

## Side-by-side evidence

[`remediation/`](remediation/) holds one image per page and width: Light on the top row, Dark below, the audited snapshot on the left, this branch on the right. Desktop is 1440px; phone is 390px. Regenerate with `visual.cjs` and `compare.cjs` ([WEBUI_DESIGN.md §11](../WEBUI_DESIGN.md#11-enforcement--change-workflow)).

| Family | Desktop | Phone |
|---|---|---|
| Expressions list | [expressions-1440](remediation/expressions-1440.webp) | [expressions-390](remediation/expressions-390.webp) |
| Expressions row menu (H1) | [disclosure-1440](remediation/disclosure-1440.webp) | [disclosure-390](remediation/disclosure-390.webp) |
| Vault, filtered selection (C1) | [vault-1440](remediation/vault-1440.webp) | [vault-390](remediation/vault-390.webp) |
| Automations · Rules | [automations-1440](remediation/automations-1440.webp) | [automations-390](remediation/automations-390.webp) |
| Rule editor · Check result (M7) | [validate-1440](remediation/validate-1440.webp) | [validate-390](remediation/validate-390.webp) |
| Welcome Flow (H7) | [welcome-1440](remediation/welcome-1440.webp) | [welcome-390](remediation/welcome-390.webp) |
| Events (H7) | [events-1440](remediation/events-1440.webp) | [events-390](remediation/events-390.webp) |
| Commands | [commands-1440](remediation/commands-1440.webp) | [commands-390](remediation/commands-390.webp) |
| Activity | [activity-1440](remediation/activity-1440.webp) | [activity-390](remediation/activity-390.webp) |
| Patchy (H8) | [patchy-1440](remediation/patchy-1440.webp) | [patchy-390](remediation/patchy-390.webp) |
| SwiftMesh (H8) | [swiftmesh-1440](remediation/swiftmesh-1440.webp) | [swiftmesh-390](remediation/swiftmesh-390.webp) |
| Recordings (M2) | [recordings-1440](remediation/recordings-1440.webp) | [recordings-390](remediation/recordings-390.webp) |
| Overview | [overview-1440](remediation/overview-1440.webp) | [overview-390](remediation/overview-390.webp) |
| Analytics (M2) | [analytics-1440](remediation/analytics-1440.webp) | [analytics-390](remediation/analytics-390.webp) |
| Settings (H5) | [settings-1440](remediation/settings-1440.webp) | [settings-390](remediation/settings-390.webp) |
| Preferences (H5, M8) | [userprefs-1440](remediation/userprefs-1440.webp) | [userprefs-390](remediation/userprefs-390.webp) |
| Component gallery (M6) | [components-1440](remediation/components-1440.webp) | [components-390](remediation/components-390.webp) |

Batch 2 compares `4909bae` (left) with the final state (right), for the pages it changed:

| Family | Desktop | Phone |
|---|---|---|
| SwiftMesh rhythm (M5) | [swiftmesh-1440](remediation/batch2/swiftmesh-1440.webp) | [swiftmesh-390](remediation/batch2/swiftmesh-390.webp) |
| Events, Moderation, Rules section gaps (M5) | [events-1440](remediation/batch2/events-1440.webp) · [moderation-1440](remediation/batch2/moderation-1440.webp) · [automations-1440](remediation/batch2/automations-1440.webp) | [events-390](remediation/batch2/events-390.webp) · [moderation-390](remediation/batch2/moderation-390.webp) · [automations-390](remediation/batch2/automations-390.webp) |
| Commands section gap (M5) | [commands-1440](remediation/batch2/commands-1440.webp) | [commands-390](remediation/batch2/commands-390.webp) |
| Overview links, launcher, menu glyph (M9, M10, L3, H8) | [overview-1440](remediation/batch2/overview-1440.webp) | [overview-390](remediation/batch2/overview-390.webp) |
| Accent text on chips and tabs (H8) | [activity-1440](remediation/batch2/activity-1440.webp) · [expressions-1440](remediation/batch2/expressions-1440.webp) | [activity-390](remediation/batch2/activity-390.webp) · [expressions-390](remediation/batch2/expressions-390.webp) |
| Preferences reset link (M10, H8) | [userprefs-1440](remediation/batch2/userprefs-1440.webp) | [userprefs-390](remediation/batch2/userprefs-390.webp) |

## Critical and high

| ID | Status | Change | Files | Tests | Limitations |
|---|---|---|---|---|---|
| **C1** Vault selection | **Verified** | Selection is trimmed to the current kind, library, collection and eligibility on every render. One `changeLibrary` transition serves the Vault card and tab and clears selection on server, kind, library and collection changes. The bulk bar shows "N selected · M hidden" with *Keep visible only*; Select all is visible on phones. Bulk *Delete from Vault* and *Move to Vault* open `confirmDestructive` naming server, count, hidden count, each item with its source server, and the effect on live copies. Cancel is focused and Escape is safe. Failure keeps the dialog, error and selection. Success clears the selection. The Swift handler validates the whole selection (all UUIDs, same kind, no duplicates) before deleting any backup. | `js/views/expressions.js`, `js/components/dialogs.js`, `../../AppModel+AdminWebExpressions.swift`, `../../Services/ExpressionVaultStore.swift` | `safety.test.cjs` C1 (both kinds, card vs tab, hidden selection, Escape, refused write, approved write with exact IDs, server change); `ExpressionUsageStoreTests.testVaultSelectionAndAdditiveMembership` (Xcode) | No real deletion run. Audio playback in the fixture is unverified. |
| **H9** Collections | **Verified** | Bulk *Add to collection* opens the existing membership chooser with nothing preselected and Save disabled until a choice. Collection removal confirms and says the assets stay. Collection cards are native buttons with a sibling delete button. An opened collection offers *Show SwiftBot* and *View archived* with counts. Swift merges memberships inside the actor for both Discord IDs and Vault UUIDs, so earlier memberships survive. | `js/views/expressions.js`, `css/expressions.css`, `../../Services/ExpressionVaultStore.swift`, `../../AppModel+AdminWebExpressions.swift` | `safety.test.cjs` H9; Xcode test above | Second-server inventory is preview data only. |
| **H1** Row menu | **Verified** | The menu is a shared `.action-popover` (native `popover`) in `design-system.css` with an opaque `--dlg-bg`/`--text` pair in explicit and system themes. `bindActionPopover` clamps it to the viewport, flips it above near the bottom, caps its height, sets `aria-expanded` and returns focus on Escape. Phone rows give actions a full-width trailing row via a container query. An open menu now recomputes its position on viewport changes and unregisters the listener on dismissal. | `css/design-system.css`, `css/expressions.css`, `js/components/dialogs.js`, `js/views/expressions.js` | `rows.test.cjs` (Chrome at 10 widths from 1440 to 320, WebKit at 1440 and 390, first and last row, light and dark); `contrast.test.cjs`  `transitions.test.cjs` in both engines. | VoiceOver not tested. |
| **H2** Hub routes and search | **Verified** | `#moderation`, `#welcome` and `#events` are registered in `navigableViews()` and titles, so reload, palette, Back and Forward agree. All updates results and counts without replacing the search field. Every Rules entry uses the same cached render and refresh, including Events → All → Rules. | `index.html`, `js/views/automations-hub.js` | `access.test.cjs` (Chrome and WebKit: deep links, reload, history, typing with delay, mid-word edit for All and Expressions). Also checked by `transitions.test.cjs` in both engines. | |
| **H3** Drawer and palette focus | **Verified** | Closed mobile drawer is `inert`; open drawer contains focus, makes the page inert, returns focus on Escape, or focuses the new page `h1` after navigating. The palette contains Tab, closes on Escape and restores its opener. Page titles are real `h1` headings. Overview Recent Activity is a named, focusable region. Weekly tiles use an in-app chevron instead of ↗. | `index.html`, `js/components/palette.js`, `js/components/dialogs.js`, `css/components.css` | `access.test.cjs` | |
| **H4** Collection and media width | **Verified** | Grid tracks use `minmax(0,1fr)` (member Clips, Patchy, Lookup, Analytics, Overview attention). The Expressions table switches layout by container width. | `css/base.css`, `css/components.css`, `css/expressions.css`, `css/refinements.css` | `layout.test.cjs` (19 views at 320, 390 and 1024, `.content` overflow); `reads.test.cjs` member Games/Recent at 320–1440 | Full 400% zoom not tested. |
| **H5** Accessible names | **Verified** | Labels, `for` attributes and step-specific names across the rule, event, Sweep, Announcer, Patchy and Welcome editors. Settings and Commands use one shared `switchRow` helper (title names the switch, description describes it). | `index.html`, `js/utils.js`, `js/views/preferences.js` | `access.test.cjs` H5 (axe name and label rules on 13 landing views and their open editors); `gallery.test.cjs`; `webui_unit_tests.mjs` (single `switchRow`) | Rewind and Game Tracker switches keep explicit `aria-label`s rather than `switchRow`, because their rows carry extra content. |
| **H6** Read failures | **Verified** | `readNotice()` gives a local loading state, then a persistent error with Retry that repeats only the failed GET, marking retained rows as stale. `readWithNotice()` wraps a view's GET with that contract, ignores superseded responses and re-renders on success. Every view read goes through `SwiftBotAPI`: Commands, Rules, Moderation, All, Activity, Expressions, Welcome, Patchy, Sweep, Lookup, Game Tracker and SwiftMesh (whose poll keeps the last map and labels it stale). Recordings already had a local load, error and *Try again*; its markup now uses the shared empty-state roles and actions. A filtered-empty Rules or Moderation list says how many rules the search hides and offers *Clear search and filter* in place, distinct from "No runs yet". The All panel now owns its read notice and Retry even after switching tabs. | `js/utils.js`, `index.html`, `js/views/activity.js`, `js/views/automations-hub.js`, `js/views/expressions.js`, `js/views/swiftmesh.js` | `reads.test.cjs` H6 (delayed then 503 on four reads, Retry without reload, simulation, Check result, Activity timer cleanup; filtered-empty count and reset with focus back in search; first-load 503 then Retry for Patchy, Sweep, Lookup, Game Tracker and SwiftMesh). Also checked by `transitions.test.cjs` in both engines. | |
| **H7** Row collisions | **Verified** | Below 640px, rows with an inline action wrap the title and badge first and give the action its own line. *Send test* is a `.mini-btn`. | `css/design-system.css`, `css/refinements.css`, `index.html` | `rows.test.cjs` (badge and action rectangles in Welcome and Events, both themes) | |
| **H8** Status and contrast | **Verified** | Patchy and Lookup keep the outcome text on phones. Map role text uses readable ink on its tint; disconnected nodes no longer fade the whole card and say "Disconnected". The dialog success colour uses the status token. Expressions shows location (*On server*, *In Vault*) as neutral metadata badges; All shows *Enabled* as plain configuration. Local check results use `.inline-result` with status tokens. Batch 2 found accent-coloured text failing in dark (active tabs and chips about 2:1, Overview links 2.4:1) where axe reports only "incomplete". New `--accent-ink` clamps the chosen accent's OKLCH lightness per theme; active tabs, chips, accent badges and in-app links use it. | `css/base.css`, `css/components.css`, `css/design-system.css`, `css/expressions.css`, `js/views/swiftmesh.js`, `js/views/expressions.js`, `js/views/automations-hub.js`, `index.html` | `contrast.test.cjs` (axe on the audited samples, failing on 7d99c0e and passing now; plus measured rendered contrast of accent text for all seven accents in light and dark, at least 4.5:1); `rows.test.cjs` outcome text | Custom wallpapers not sampled. Two local buttons (`.ac-combo-more-btn`, the Recordings suggestions button) still use raw accent text: the drift guard treats them as local control variants, so they should move to a shared primitive rather than be restyled. |

## Medium and low

| ID | Status | Change | Files | Tests | Limitations |
|---|---|---|---|---|---|
| **M1** Search | **Verified** | Rules and Moderation use `label.search-field` in `.page-filters`; Expressions search is leading in its filter row; Activity reset is a `.tertiary-action`. Measured in every view: every list filter is 360px at desktop and the full row on phones. Rewind's phrase explorer is a query form with its own *Count* button, so it keeps its card width, as the audit's Rewind row recommends. | `index.html`, `js/views/expressions.js`, `js/views/activity.js`, `css/refinements.css` | `layout.test.cjs` M1 M10 (one filter width across 19 views at 1440 and 390); `access.test.cjs` typing | |
| **M2** Mode and filter placement | **Verified** | Analytics period and Recordings Recent/Games moved to `.page-toolbar`; Recordings filters became `.field-select`s in `.page-filters` (bespoke `.media-filter` retired); the clip player's search sits with *More recordings*. | `index.html`, `css/components.css`, `css/design-system.css` | `layout.test.cjs`; visual comparisons | |
| **M3** Add and refresh | **Verified** | Moderation, Events and SwiftMesh reload with one named header `.icon-btn`. Sweep suggestions use compact actions with a quiet Dismiss. Game Tracker's per-game Add is a `.mini-btn` in the group heading. Both SwiftMesh failover launchers say *Run Failover Test*, share one guard, and the disabled header button gives its reason. Game Tracker keeps *Post Settings* in the header plus the contextual row below the fold, which the audit's treatment permits. | `index.html`, `js/views/swiftmesh.js`, `css/components.css`, `css/refinements.css` | visual comparisons; `access.test.cjs` names | |
| **M4** Confirmation | **Verified** | Memory's armed second click, SwiftMesh's blue Forget dialog and the custom `confirmThen` now use `confirmDialog`/`confirmDestructive`. | `index.html`, `js/views/swiftmesh.js`, `js/components/dialogs.js` | `safety.test.cjs`; `gallery.test.cjs` (nested and standalone confirmation, refused write keeps error); `webui_unit_tests.mjs` bans armed buttons | |
| **M5** Rhythm | **Verified** | Activity's 22px JS gap moved to `--page-section-gap`; the hub header reserves its first row so all five tabs share one height. Batch 2 measured every peer page: SwiftMesh had 26px after its summary (the shell's grid gap stacked on the summary margin), Commands used 22px between groups, and the hub used inline 24px margins (plus a 24px Events margin). All now use 16px (`--page-region-gap`) after a summary or filters and 20px (`--page-section-gap`) between sections, through the new `.page-section` primitive. | `css/design-system.css`, `css/components.css`, `css/base.css`, `js/views/activity.js`, `index.html` | `layout.test.cjs` M5 (hub header) and M5 rhythm (10 pages at 1440 and 390) | |
| **M6** Gallery fidelity | **Verified** | The gallery uses the production ancestors, real `h1`, production dialogs, row menus, `switchRow`, `readNotice`, `.page-toolbar`, `.inline-result` and a refused standalone deletion. Light, Dark and System are explicit. | `../../../../Tools/AdminPreview/components.html` | `gallery.test.cjs` (21/19px title, menu bounds, axe ARIA rules, nested confirm keeps draft, refused confirm keeps error) | |
| **M7** Tokens and literals | **Verified** | One token scale for titles, section gaps, dialog and popover surfaces, theme-aware outcome ink and stable decorative fills. Consolidated switch and modal feedback styles, Ready/Off, Duplicate, editor layout, help spacing, Expressions summary units and chart spacing. Inline styles in production markup and scripts fell from 174 to 77. | `css/{design-system,base,components,expressions,refinements}.css`, `index.html`, `js/views/expressions.js` | `webui_unit_tests.mjs`, `contrast.test.cjs` (rendered Ready and Duplicate contrast, track geometry and capacity bars), `layout.test.cjs`, `visual.cjs` | Dynamic chart dimensions, source and role colours, wallpaper, progress, icon gradients and preview values remain data-driven. Fixture checks cover representative states. |
| **M8** Tab and choice semantics | **Verified** | Analytics period and series, Recordings and member layouts are `role="group"` with `aria-pressed` and roving keys (`bindChoiceKeys`). Expressions kind and scope tabs and Preferences radiogroups gained arrow, Home and End and names. Expressions now keeps its mounted tablists across renders, so the activated tab is the same node and keeps focus. | `index.html`, `js/utils.js`, `js/views/expressions.js`, `js/views/preferences.js` | `gallery.test.cjs` axe ARIA; `access.test.cjs` M8 (same node, focus, arrow keys, kind switch resets scope) | |
| **M9** Label in name | **Verified** | Row edit buttons in Rules, Moderation, Welcome, Events, Announcer, Game Tracker, Patchy, Sweep and Lookup take their name from their visible title and summary instead of an `aria-label` that hid them. Voice members are named by their visible name and time, followed by a visually hidden ", actions". The launcher's visible label is "Jump to a section"; on phones it is visually hidden but still names the button, and ⌘K is exposed as `aria-keyshortcuts`. | `index.html`, `css/components.css`, `css/design-system.css` (`.visually-hidden`) | `access.test.cjs` M9 (axe `label-content-name-mismatch` on 19 views at 1440 and 390) and H5 (same rule in open editors) | VoiceOver and Voice Control not tested by hand. |
| **M10** Target size | **Verified** | Expression checkboxes and Select all are 24×24 (the rule now outranks the 17px `#appShell` default, which had silently won). Overview's *View Activity* and *Explore Analytics*, *Reset to defaults*, and the template disclosure are at least 24px high. Switches measure 42×25. | `css/expressions.css`, `css/components.css`, `css/refinements.css` | `layout.test.cjs` M1 M10 (no control under 24px in any view at 1440 or 390; inline prose links excepted per WCAG 2.5.8) | |
| **M11** Motion and reflow | **Verified** | Scripted smooth scrolling honours reduced motion in five places; 320px overflow fixed on Overview, Analytics, Rewind, Patchy and Lookup. CSS motion, including topology transitions, is already suppressed by the resolved `data-motion` rule. Batch 2 fixed the scripted motion: the count-up no longer runs, and Replay does not advance on a timer under reduced motion. Replay is also `aria-modal`, contains Tab, keeps focus on the arrow pressed and returns focus to *Play* on close. | `index.html`, `css/*.css` | `layout.test.cjs` H4 M11 (reflow) and M11 reduced motion (no running animations in any view, no count-up, Replay still after 15s on a fake clock that does advance it with motion allowed; focus containment and return) | |
| **L1** Standby | **Verified** | Unchanged and read-only; checked in both appearances. | — | `gallery.test.cjs` L1 | Worker, offline and Primary-link variants not available in the fixture. |
| **L2** Typography and glyphs | **Verified** | Game Tracker group heading uses the standard 13px `Title · Count` with no extra glyph. Every sidebar destination uses the same Lucide glyph as its page title. | `index.html`, `css/components.css` | `access.test.cjs` L2 L3; visual comparisons | |
| **L3** Icons | **Verified** | Interface glyphs are Lucide: in-app ↗ and trailing → became a chevron, the phone menu ☰ became `menu`, step reorder ↑/↓ became `arrow-up`/`arrow-down`, and the condition remove × became `x`. The unused Tabler renderer is gone: `assets/tabler-icons.js`, its `AdminWebServer.swift` route, the fallback lookup and the dead `.tabler` rule. No HTML, JS, service worker, test or website loaded it. | `index.html`, `js/views/expressions.js`, `css/base.css`, `css/components.css`, `../../AdminWebServer.swift` | `access.test.cjs` L2 L3 (no text-glyph controls, no Tabler); icons checked rendered in the drawer, Overview and the rule editor; Xcode build and `AdminWebCopyTests` | |
| **L4** Dead styles | **Verified** | Removed with no consumers in HTML, JS, Swift, the preview tools or website sources (including dynamic class construction): drawer header/footer, `.expr-item`, `.expr-actions`, `.expr-count`, `.expr-menu*`, `.gt-game-*`, `.media-filter*`, `.auto-icon-btn`, `.auto-toolbar`, `.cv-usage-*`, `.mesh-pair-*`, `.an-hours*`, `.mesh-ok`/`.mesh-bad`. | `css/base.css`, `css/components.css`, `css/expressions.css`, `css/refinements.css` | full browser suite and visual comparisons | `standby 2.html` was confirmed an older copy (no `design-system.css`, different surfaces) with no reference in Swift, packaging, tests or tools, and removed in the 2026-12-15 pass. |

## Architecture and debt pass (2026-12-15)

A focused second pass on top of the remediated baseline (`b76749a`). Not a redesign: the only intended visual change is M7's status text. Committed to `main` locally; **not pushed**.

### Commits

| Commit | Change | Visible change |
|---|---|---|
| `d833142` | `visual.cjs` captures every feature page, its editor and member home (120 captures) | — |
| `e09a81c` | Removed `standby 2.html` (L4) | — |
| `153af06` | Removed 30 unreferenced top-level JS declarations, 120 unconsumed CSS classes (196 selectors, 171 rules), 5 unused or shadowed keyframes, 11 unread tokens | none (120/120 identical) |
| `f706e5b` | Captures wait for on-screen images, so identical revisions compare identical | — |
| `aad4f5b` | Announcer text channels use the shared channel picker; the shared picker gains a `.tertiary-action` *Show more* outside the listbox, arrow-key loading, *Already selected*; Recordings *View all* is a plain `.tertiary-action` with a chevron (L3) | open picker footer; *View all* no longer accent |
| `e3efaa9` | Ten GET loaders use `SwiftBotAPI.getJSON`; error codes stay on `err.code`; one `requestErrorBody` replaces nine copies of `JSON.parse(error.message)` | none |
| `08f0d1e` | The page's `postJSON` delegates to `SwiftBotAPI.postJSON` | refused writes show the caller's message instead of raw JSON |
| `2e3bf93` | M7 status text and glyphs on `--status-*` | 11 captures: Activity and Analytics (both themes), Expressions (Light) |
| `26fbfb7` | Overview's three timers registered with `SwiftBotLifecycle` | none |
| `c562669` | Channel/role picker moved to `js/components/discord-picker.js` | none |
| `51ad3fb` | Sweep's eight layout `style=` became dialog-scoped rules (computed styles measured identical) | none |
| `b3e5e49` | Picker test: pointer moved off the list before key checks (hover race) | — |
| `ebdec4d` | Sweep moved verbatim to `js/views/sweep.js` | none |
| `ab452c1` | Rule follow-up dialog no longer leaks a listener onto `#modalBody`; contract test forbids it and its negative checks read every module | none |
| `c54bcc3` | Drift guard: dropping members from a top-level selector list is a removal, not a new record (tested, including the cases it must still flag) | — |
| `e2276f0` | Removed 23 more unused classes (33 rules, 5 lists narrowed) and the unread `--bg-grid-dot` token | none (120/120 identical) |
| `c1a0bbf` | Overview status line and attention icons use `--ops-ink` (`--status-*`) while fills keep `--ops-color`; Wiki preview error and message bar text use `--status-failed` | Overview in Light: darker amber and red text and icons; Dark imperceptible |
| `0b3c12a` | Failed commands read red: new shared `.ub-item.is-failed` row state in `design-system.css` (title in `--status-failed`), used by Activity for failed commands, shown in the gallery and pinned by a browser test; the dead-screen `.event-item.error .event-title` rule raised to the specificity that applies | Activity: a failed command's title is red in Light and Dark; other errors keep their Error label only |

### Source metrics

Measured with an AST/PostCSS script over `Sources/SwiftBot/Resources/admin` before (`b76749a`) and after (`ab452c1`).

| Measure | Before | After |
|---|---|---|
| Admin source lines (all files) | 25,904 | 24,355 |
| `index.html` lines / inline script lines | 13,921 / 13,255 | 12,563 / 11,895 |
| Inline-script top-level functions / bindings | 386 / 133 | 349 / 116 |
| CSS rules / declarations | 2,303 / 8,345 | 2,125 / 7,673 |
| CSS hex / rgb() literals | 408 / 441 | 376 / 361 |
| CSS `!important` | 29 | 25 |
| `base.css` lines | 4,326 | 3,363 |
| Inline `style=` (all sources) | 188 | 174 |
| Raw `fetch(` calls | 51 | 40 |
| `SwiftBotAPI` calls | 10 | 21 |
| Page-wide `setInterval` | 7 | 4 |
| `SwiftBotLifecycle` registrations | 7 | 12 |
| Selectors defined in more than one stylesheet | 64 | 62 |
| Functions over 100 lines | 36 | 35 |
| JS modules | 13 | 15 (`components/discord-picker.js`, `views/sweep.js`) |

### How removals were verified

Every removed declaration, class, keyframe and token was searched for in every HTML, JS, CSS and Swift file, the preview tools, the gallery and the tests, including dynamic class building (`'prefix-' + x`, template literals) and string lookups; the page has no `window[name]` or `eval`. Selectors were removed only where every member of the list was dead; see the debt list for the exceptions. Moves were checked line for line (removed lines equal the module body).

### Validation

- `node --test Tools/AdminPreview/webui_unit_tests.mjs`: 9 tests, 0 failures (contract tests and drift guard)
- `npm test` in `Tools/AdminPreview/regression`, Chrome and WebKit: 28 tests, 0 failures (new: `pickers.test.cjs`, `lifecycle.test.cjs`)
- `node drift.cjs b76749a`: no new drift across the pass
- `xcodebuild … -only-testing:SwiftBotTests/AdminWebCopyTests -only-testing:SwiftBotTests/ExpressionUsageStoreTests -only-testing:SwiftBotTests/SidebarLayoutTests`: 21 tests, 0 failures
- `visual.cjs`, 120 captures (every page, editor, member home, Light and Dark, 1440 and 390) against `b76749a`: 109 identical; the 11 that differ are the reviewed M7 changes
- No authentication, permission, role or backend code changed. Every fixture write was intercepted locally.

The Sweep digest's collapsed line breaks, listed as an open question earlier, are not a defect: the server asks the model for two or three sentences of plain prose, so there are no line breaks to keep, and `pre-wrap` would only show stray whitespace. No change.

### Remaining debt

The [playback and session report](LIFECYCLE-2026-12-15.md) documents the current limits. The [previous report](RELIABILITY-2026-12-15.md) records the transport and editor migrations.

| Area | Verified on 15 December | Remaining limits |
|---|---|---|
| H6 and M2 · Recordings | A late probe preserves the full HLS timeline. Seeking waits for busy encoders, supports explicit Retry and releases the player on exit. A local AVFoundation clip export produced the requested playable range. | Browser tests use the bundled Hls.js player and synthetic media. Native Safari playback, live remote Macs and multi-view export remain separate checks. |
| H3 · Palette | Cold Overview starts 12 API reads. The palette and Recordings share a single on-demand first page. A delayed count preserves keyboard selection and focus. | A cold palette uses the existing static hint while the first page loads. |
| M6, M7 and M11 · Shared styles | Flexible fields, switch contents, scope, save feedback and connection notices moved to `design-system.css`. The gallery and peer dialogs passed browser comparisons. | `refinements.css` still carries active sidebar, hub and responsive rules. Review these with their owning pages before further removal. |
| Session and navigation | Long runs covered repeated navigation, editor dismissal, playback, logout and login. JSON read deadlines are cleared on settlement. | Heap measurements include engine compilation and browser instrumentation. The checks cover specific routes and resources, without a universal heap limit. |
| Visual checks | The comparison suite includes 39 states per appearance and width. | GitHub creates the visual review artifact on pull requests. Pushes run contracts, drift and browser checks. |

## Enforcement (audit §Enforcement 1–6)

| # | Status | Implementation |
|---|---|---|
| 1 One reference per decision | Done | [WEBUI_DESIGN.md §11](../WEBUI_DESIGN.md#11-enforcement--change-workflow) assigns intent, values, specimens and layout to one owner each; no new framework or override file. |
| 2 Docs match the implementation | Done | `WEBUI_DESIGN.md` (21/19px titles, 13px groups, 18px dialogs, 44px hub header, static header, Expressions in navigation, current file tree, new helpers), `AI_CONTEXT.md` (active automation pipeline, WebUI section and checklist), `AGENTS.md` (variant rule, peer-page paragraph, fixture safety, browser suite). |
| 3 Exercise the actual gallery | Done | See M6. |
| 4 Stronger Node tests | Done | `webui_unit_tests.mjs` adds contract tests and runs `regression/drift.cjs`, which compares with `main` and fails on new control variants, literal semantic colours, ID-scoped field overrides, control-token redefinitions, `!important`, layout `style=` and new stylesheets. Switch parts, logical and physical sizes, new shared control class names and nested scopes are covered. Exceptions need an exact match, task, peer, reason and screenshot with matching guide entries. |
| 5 Visual checks | Locally verified | `.github/workflows/webui.yml` runs the same `visual.cjs` harness over the PR base and proposed version on macOS 15. Strict `compare.cjs` rejects missing pairs and generates a change summary and paired images for human review. Inspect the `webui-visual-review` artifact before approval. GitHub-hosted upload and review remain untested locally. |
| 6 Tests separate from publishing | Done | Captures go to temporary folders or this directory, never `Website/`. `AdminWebCopyTests` still covers packaging. |

## Earlier validation run

Final run after batch 2:

- `node --test Tools/AdminPreview/webui_unit_tests.mjs`: 9 tests, 0 failures (including the drift guard)
- `npm test` in `Tools/AdminPreview/regression` (Chrome and WebKit): 23 tests, 0 failures
- `node drift.cjs 4909bae` (all of batch 2): no new drift
- `xcodebuild … test -only-testing:SwiftBotTests/AdminWebCopyTests -only-testing:SwiftBotTests/ExpressionUsageStoreTests -only-testing:SwiftBotTests/SidebarLayoutTests`: 21 tests, 0 failures; the built app bundles `lucide.min.js` and no Tabler asset
