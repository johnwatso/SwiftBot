# SwiftBot Admin WebUI consistency audit

**14 December 2026** · [SwiftBot snapshot 7d99c0e](https://github.com/johnwatso/SwiftBot/tree/7d99c0e) · Audit and implementation plan only

[Evidence index](EVIDENCE.md) · [Page review](#page-review) · [Cross-page matrix](#cross-page-matrix) · [Implementation inventory](#implementation-inventory) · [Canonical patterns](#canonical-patterns) · [Accessibility](#accessibility) · [Roadmap](#roadmap) · [Enforcement](#enforcement)

## Executive summary

**Start with selection safety in Expressions.** Selecting three Vault items, filtering to one visible row and clicking Delete sent all three IDs immediately. The single-item path asks for confirmation. The browser intercepted the bulk request before delivery. No files were deleted.

**Keep the current visual foundation.** On the 1440px desktop, every ordinary admin destination opened with the same 44px header at x=268, y=18. Commands, Activity, Rules, Patchy and Lookup all put their summary at y=78. Aurora, compact white or dark panels, the five sidebar groups, the footer and the single Automations shell are good foundations. The largest inconsistencies appear *after* the header, when controls wrap, or when an interaction rebuilds the page.

**Prioritize usable controls over new styling.** The highest-impact problems include invisible menu labels, lost keyboard focus, broken hub history, overlapping actions and missing status text. A shared class alone cannot prevent them. Many pages already use the right CSS while composing it differently or giving it different keyboard behavior. Repair the shared contracts and test rendered behavior before retiring older rules.

### Scope and confidence

- Reviewed [AI context](../AI_CONTEXT.md), [native design guidance](../DESIGN.md), [WebUI specification](../WEBUI_DESIGN.md), [agent rules](../../AGENTS.md), [preview server](../../Tools/AdminPreview/server.js), [gallery](../../Tools/AdminPreview/components.html), tests, the [admin shell](../../Sources/SwiftBot/Resources/admin/index.html), its styles and controllers. Source anchors below are relative to [Resources/admin](../../Sources/SwiftBot/Resources/admin/) unless stated otherwise. Line numbers refer to the audited snapshot.
- Ran isolated local fixtures on ports 49271 and 49272, the latter with `STANDBY=1`. Used Playwright with Chrome 159 on macOS at 1440×940 and 390×844 in light and dark, plus 1024×940 and 320×844 in light. The matrix spans 20 admin views including the five hub tabs, plus Standby and the development gallery. Also visited signed-out and member views. [Measurements and screenshots](EVIDENCE.md#destination-captures-and-measurements) include local scroll containers.
- Rechecked Expressions, Welcome, Events, All, Patchy and Recordings in Playwright WebKit 27.2 at 390 and 1440 in dark. Key workflows included real typing, keyboard traversal, hover, selected and disabled controls, dialogs, overlays, filtered lists, preview validation and simulation. Delayed and failed reads were injected locally. Images are compressed browser captures. Comparisons use crops from those captures.
- **Verified** means rendered or reproduced unless explicitly tagged *source only* or *candidate*. Proposed treatments are recommendations. **Critical** means a credible irreversible mistake. **High** means a blocked, misleading or inaccessible common task. **Medium** covers avoidable confusion and recurring implementation drift. **Low** covers polish and cleanup. Page ratings reflect the highest issue cited for that surface.
- The review sampled interaction states and cannot certify WCAG conformance. No production server, live Discord, passkey ceremony, real media stream, failover, send, upgrade or irreversible write was exercised. Third-party requests were blocked. Broken remote avatars, artwork and unavailable video are fixture limitations. Worker takeover, real permission combinations, all custom accents and wallpapers, VoiceOver, physical touch devices and full 400% zoom remain unverified. A narrow viewport is a reflow probe.

## Three workflows to fix first

### C1 · Critical · Confirm the actual Vault selection

| Step | Observed result | Required behavior |
|---|---|---|
| Emojis → Vault → select all visible | [Three selected](evidence/1440l-expressions-vaultbulk.webp). The fixture has five backups and hides two SwiftBot entries. | Define Select all as all visible eligible items. Show the difference between total and visible. |
| Search for `crown` | [One row, three selected](evidence/vault-filter.webp). Delete from Vault immediately attempted `bulkAction` with `id=deleteVault` and three IDs. | Show how many selected items are hidden and offer a visible-only choice. Before a request, name the server, count, items and effect on backups versus live copies. Default to Cancel. |
| Compare a row's More actions → Delete permanently | [Single-item warning](evidence/1440l-expressions-delete.webp) explains scope first. | Use that distinction for bulk deletion. Preserve selection on failure, refresh and clear on success. |
| Select all On server, then choose the Vault **summary card** | [Three selected but no boxes checked](evidence/vault-card.webp). The Vault **tab** clears selection. | Send both entry points through the same local transition. Clear selections across server, library and kind changes. Never reinterpret live IDs as Vault IDs. |

**Cause.** `js/views/expressions.js` 605–629, 804–812, 971–984, 1020–1048. A single `selectedIDs` set survives filtering. Bulk dispatch sends the whole set directly. The card and tab have different handlers. [The Swift handler](../../Sources/SwiftBot/AppModel+AdminWebExpressions.swift#L517) iterates valid UUIDs for deletion. Fixture IDs are synthetic. The confirmed defect is the browser's request and missing guard, with actual data loss a risk. Apply the same contract to audio. Test in a request-intercepting fixture only.

### H1 · High · Keep the Expressions menu visible and readable

![Same More actions menu on desktop light, desktop dark and phone dark](evidence/popovers.webp)

*Left to right, desktop light, desktop dark and phone dark.* In dark, normal menu text is white at 94% on opaque white, effectively **1.00∶1**. Delete is the most visible label. At 390px the 196px popover spans x=−139…57. The Swap button is also clipped. Chrome and WebKit agree. Explicit Dark in Preferences reproduces the color failure.

`css/expressions.css` 150–162, 286–331, 535–549 moves the metadata to columns 2 through the end on phones. Auto-placement leaves the actions in a 24px first column. The menu anchors right to this group. Its `--dlg-bg` fallback is white outside the scope of `css/components.css` 1639–1735. Give actions a full-width trailing row, clamp the menu to the available viewport, flip above near the bottom and cap scroll height. Provide a paired opaque surface and ink in both themes. Preserve the native buttons and download link. Verify the first and last row of each library at 320, 390, 820, 880, 1024 and desktop.

### H2 · High · Keep users on the requested Automations tab and in the search field

| Reproduction | Result | Source and acceptance test |
|---|---|---|
| Open `#moderation`, `#welcome` or `#events` in a fresh preview | Each fell back to Overview and cleared the hash. The tabs themselves work. Rules → Right → End → Back produced `#moderation` while Events stayed selected. | `index.html` 12462–12513 and 13363–68 derive allowed routes and titles from sidebar buttons. `js/views/automations-hub.js` 164–202 knows about the child routes. Include these three existing routes in startup, title and history handling. Preserve sidebar highlighting and role checks. Test reload, palette, Back and Forward. |
| Type `party` one key at a time in All | [Only “p” remained](evidence/typing.webp), with focus on the document. WebKit reproduced it. Rules, Moderation, Commands, Activity and Expressions retained all five letters. | `js/views/automations-hub.js` 51–60, 120–156 rebuilds the panel on each input. Keep search and type nodes mounted. Replace the result list and counts only, as Rules does in `index.html` 4666–4691. Verify caret, selection and keyboard focus. A test that sets the whole value at once misses this. |

All and Rules share `#automations` today. Preserve that convention unless a separate link for All is explicitly adopted. The three documented specialist routes already have public hashes.

## Page review

Each admin destination has a desktop capture. The [evidence index](EVIDENCE.md) pairs it with the mobile view and links the secondary states. Issue IDs connect observations to remedies here and below.

| Destination and priority | Finding and implementation | Treatment |
|---|---|---|
| [Overview](evidence/1440l-overview.webp) · High H3 | Expanded details keep the health summary intact. Recent Activity scrolls without a keyboard target. Weekly tiles show ↗ for local navigation. `index.html` 221–285, 13690–13707, `components.css` 1617. | Keep the greeting and attention strip. Name and focus the scroll region when scrollable. Use an in-app chevron. Fix the palette and drawer focus paths below. |
| [Activity](evidence/1440l-activity.webp) · Medium M1 | Good left search, pressed filter chips and explicit log confirmation. Deselect all falls back to a text link styled via `cmd-row-link`. `js/views/activity.js` 90–99, 137–154 sets a 22px gap in JS. | Use this search and filter structure as the reference. Use tertiary reset and put group rhythm in CSS. Preserve the difference between no filters and no matches. |
| [Analytics](evidence/1440l-analytics.webp) · High H4 | Period lives in the header, series inside the chart. [Focus tooltip](evidence/analytics-chart.webp) works. At 320 the main scroller gains 35px. `index.html` 319, 3279–3299, 3403–3430, `components.css` 700–735. | Keep series scoped to chart, period immediately below page identity. Constrain chart and ranking grids, thin axis labels, expose exact values in accessible text. |
| [Commands](evidence/1440l-commands.webp) · High H5/H6 | Strong baseline for searchable collections. Master toggle lacks a name. Failed catalog fetch leaves just a title. Music watcher is a contextual editor. `index.html` 2978–3012, 4446–4453. | Label the master switch, keep search stable and show retry inline. Preserve Music's preview in the shared modal. |
| [All](evidence/1440l-all.webp) · High H2 | Search loses focus. “Enabled” is presented with an operational badge while other tabs offer switches. `js/views/automations-hub.js` 119–156. | Keep All as a cross-category index. Use plain configuration labels and stable search. Do not introduce another edit switch here. |
| [Rules](evidence/1440l-automations.webp) · High H5/H6 | Empty runs and empty results look similar. [Simulation result](evidence/simRun.webp) renders text but throws `node is not defined` in `index.html` 5117–5121 before icon refresh. | Keep WHEN, IF, THEN, Check and Simulate. Use the actual result element for fallback handling. Test success and failure with no page errors and meaningful validation text. |
| [Moderation](evidence/1440l-moderation.webp) · High H2 | Refresh uses a square secondary button styled by `.auto-icon-btn`, Events uses text. Templates expand inside the list. `index.html` 520–522, 4700–4733. | Keep enforcement history and template disclosure. Use the shared named header icon for reload. Repair the deep link. |
| [Welcome Flow](evidence/390d-welcome.webp) · High H7 | Step 2 collides with Send test. Editor has an unnamed minimum-age input. `index.html` near `welcomeRuleSubtitle` and `wfMinAge`. | Preserve ordering, preview and contextual test. Wrap the badge and action separately, label the field. |
| [Events](evidence/390d-events.webp) · High H7/H5 | Scheduled collides with Add announcement. [New announcement](evidence/390d-events-new.webp) reuses the rule editor and its label gaps. `index.html` `renderDiscordEvents`, `renderAutomationEditorBody`. | Keep the action with its event. Move it below the text when necessary. Preserve scheduling, timing and cancellation behavior. |
| [Announcer](evidence/1440l-announcer.webp) · High H5 | Connection actions correctly stay with connection state. [Editor](evidence/1440l-announcer-edit.webp) has three unnamed selects and a bespoke icon and tint line. `index.html` 8560–8820. | Retain the operational panel and voice-specific controls. Associate labels and keep row actions compact. |
| [Emojis](evidence/1440l-expressions.webp) · Critical C1 | [Vault](evidence/1440l-expressions-vault.webp), [Collections](evidence/1440l-expressions-collections.webp), rename, insights, Swap and bulk selection share one render function. Header “Backup all (4)” spans both kinds, footer counts only this kind. `js/views/expressions.js` 685–710, 902–970. | Resolve C1 and H1. Say “Back up all” with explicit cross-library scope. Show visible versus total counts and preserve protection warnings. |
| [Soundboard](evidence/1440l-expressions-sound.webp) · Critical C1 | Shares the same delete and overflow paths. [Vault](evidence/1440l-expressions-soundvault.webp) and [Collections](evidence/1440l-expressions-soundcollections.webp) use the emoji layout. Import audio is styled as a filter. `expressions.js` 432–458, 819–838, 954–964. | Keep waveform, volume, play and import. Put Import in the library action slot. Keep filter chips for predicates only. Actual audio unverified. |
| [Game Tracker](evidence/1440l-gametracker.webp) · High H5 | Header Add Player competes with a 28px per-game Add and a separate 15px/700 heading. Post Settings opens from two places. `components.css` 534–544, `index.html` 7119–20, 7528–7716. | Keep the scoped shortcut because it preselects the game. Use `.mini-btn` and group heading. Preserve the [post preview](evidence/1440l-gametracker-post.webp), rank/session and player modes. |
| [Patchy](evidence/390d-patchy.webp) · High H8 | A failed target with monitoring on shows a red dot and green switch. The reason disappears on phones. `index.html` 9513–16, 9555. | Keep monitoring separate from last outcome. Render a short failure label and detail. Preserve provider artwork and the source chooser. |
| [Sweep](evidence/1440l-sweep.webp) · High H5 | Four suggestion cards repeat filled Review next to Preview and Dismiss beneath New Rule. `index.html` 7988–8014, 8336–8346. | Make Review compact secondary, Preview secondary or tertiary and Dismiss quiet. Retain the [dry-run report](evidence/sweep-pv.webp) and the safety section. Label schedule and task controls. |
| [Lookup](evidence/390d-wikibridge.webp) · High H8 | Same mobile status loss as Patchy. Master and answers switches are unnamed. `index.html` 10181–83, 10215–25. | Reuse the target row and named switch. Keep Primary as configuration metadata and the in-editor lookup trial. |
| [Recordings](evidence/1440l-recordings.webp) · High H4 | Recent, Games, filters and Who records share the header. [Watching a clip](evidence/recordings-player.webp) puts search back there. `index.html` 11752, 11886–11904. | Separate library modes from filters. Place suggestion search next to More recordings. Keep Library back navigation, game wall, match correction and player layout. |
| [Rewind](evidence/1440l-rewind.webp) · High H5 | The Replay hero and story are purposeful. Metric values truncate, the 320px scroller grows 30px and four delivery switches lack names. `index.html` 3709–3750, 3839–3894. | Keep the presentation inside Replay, allow dates to wrap and label delivery controls. Phrase explorer is a local query, so retain it in that section. |
| [SwiftMesh](evidence/1440l-swiftmesh.webp) · High H8 | Low-contrast role text on the map. Run Failover Test and Run test occupy different locations. Forget uses a blue confirmation despite a red launcher. `js/views/swiftmesh.js` 50–72, 198–99, 765–66. | Separate role from health. Both use the same guard and prompt. Keep the action near the readiness information and preserve header access with a consistent label. Explain reversible removal and use consistent emphasis. Retain the accessible node list. |
| [Settings](evidence/1440l-settings.webp) · High H5 | Effective form grouping. 15 switches lack names. [Memory](evidence/1440l-settings-memory.webp) arms a second click while [Clear Cache](evidence/1440l-settings-clear.webp) uses a confirmation. `index.html` 10802, 11312–60. | Repair `switchRow` once and use stacked confirmation for irreversible clears within an editor. Keep access, permissions, AI and operator groups distinct. |
| [Preferences](evidence/1440l-userprefs.webp) · High H5 | Theme and wallpaper previews are useful. Start page is unnamed. Density and motion use button radios. `js/views/preferences.js` 28–35, 109–135. | Keep previews, give each group a label and correct radio keyboard behavior. Preserve per-user browser scope and passkey management. |
| [Standby](evidence/390d-standby.webp) · Low L1 | `standby.html` is appropriately read-only, with a separate palette. No authoritative Primary link appeared in this fixture. | Retain the small surface. Compare its light and dark semantic colors during token updates. Verify Worker, offline and safe Primary-link variants later. |
| [Sign-in](evidence/login1440.webp) and [member home](evidence/member390.webp) · High H4 for Clips | [Replay](evidence/memberreplay390.webp) fits. [Clips → Games](evidence/memberclips390.webp) pushes the mode switch to x=1260 on a 390px phone, x=1520 at 1440. [Recent](evidence/memberrecent390.webp) fits. `base.css` 488–492, `components.css` 1222, `index.html` 2409–2448. | Bound the library's grid tracks with `minmax(0,1fr)` and `min-width:0`. Scroll only the Latest strip. Keep authentication and member navigation distinct from administration. |

## Cross-page matrix

### Equivalent searches

![Commands, Rules and Expressions search treatments, aligned to the same desktop content edge](evidence/search.webp)

*Commands, Rules and the Expressions library at 1440px.* The first two searches serve the same purpose. The third follows a library selector. Compare their position within the filter region, independent of the optional regions above it.

| Pattern and priority | Verified differences | Source → one treatment |
|---|---|---|
| M1 · Medium · Search | Commands and Activity use a 360×38 left wrapper with icon at x=268, y=160. Rules uses a 1024×38 unadorned input at x=268, y=158. All is 968px wide. Expressions uses a 228×38 wrapper at x=1032, y=275. | `index.html` 306, 420, 531–546, `automations-hub.js` 128–138, `expressions.js` 932–952. Use a left `.search-field` in `.page-filters`, with sort following. Put library tabs immediately above if space is limited. |
| M2 · Medium · Mode, scope and action position | Expressions has a dedicated mode row. Analytics and Recordings use header space, while tabs and filters share a line in Expressions. Recordings grows from 44px to 127px at 1024 and 167px at 390. | `index.html` 319, 399, 11886–11904, `css/components.css` 1065–1093. Keep irreversible or global actions and server scope in header. Put modes in `.page-toolbar`, then summary, then filters. Keep the hub's centered exception. |
| M3 · Medium · Add and refresh | Game Tracker wraps to 132px on phone. Its scoped Add preselects a game. Sweep repeats blue Review. Moderation has an icon-sized secondary, Expressions a real icon button, SwiftMesh a text Refresh. | `index.html` 432–434, 520–522, 7230–36, 7993–94, `expressions.js` 688–699. Use one primary per action area, one named reload icon, and compact contextual actions. Keep text for Check Now, which starts work. |
| H7 · High · Row collisions | At 390, Welcome Step 2 spans x=155–212 while Send test starts at 185. Scheduled ends at 227 while Add announcement starts at 202. Both pairs also intersect vertically. | `css/design-system.css` 820–908 and `css/refinements.css` 103–106. Intrinsic title and badge widths compete with nonshrinking actions. Allow the title/badge to wrap and give the action its own line below the breakpoint where it first collides. |
| H4 · High · Collection width | Expressions has 736px of available content at 1024. Its grid extends to 779px and the pane scrolls an extra 20px. At 390 the header disappears and actions fall into the checkbox track. | `css/expressions.css` 154–175, 535–549. Switch layout against available container width. Retain names for hidden headings and align actions explicitly. Do not mask overflow at the shell. |
| H8 · High · Status vs configuration | Patchy and Lookup hide the entire outcome and time below 641px. All colors enabled rules healthy. Expressions uses Healthy for “On server” and Disabled for “In Vault”. | `css/components.css` 151–155, `automations-hub.js` 123–149, `expressions.js` 836–841. Keep short text for outcomes. Use metadata badges for location and configuration, reserve operational colors for measured health. |
| H6 · High · Feedback | In simulated 503s [Commands](evidence/commands-503.webp) goes blank under the title, [Rules](evidence/automations-503.webp) retains empty filters, [Activity](evidence/activity-503.webp) and [Expressions](evidence/expressions-503.webp) show messages without Retry. | `index.html` 4446, 4654, 12639, 13355, `activity.js` 67–77, `expressions.js` 665–670. Expose local loading, error, stale, empty and filtered-empty states separately. Retry the failed read only. |
| M4 · Medium · Confirmation | [Clear log](evidence/1440l-activity-clear.webp) is a red small dialog, [rule delete](evidence/ruledelete.webp) a stacked alert, [Forget](evidence/1440l-swiftmesh-forget.webp) blue, Memory a second click, Vault bulk and collection delete immediate. | `js/components/dialogs.js` 121–193, `swiftmesh.js` 715–725, `index.html` 11351–60, `expressions.js` 1015–48. Choose by consequence and whether a draft must stay open. See C1 for the critical case. |
| M5 · Medium · Rhythm | Direct summary → next region is 18px on Commands, 16px in Rules. A 64px SwiftMesh summary ending at 142 is followed by its heading at 168. Welcome's narrow header is 84px, other hub tabs 86px. | `css/components.css` 298, 301, 490, `refinements.css` 51–76, 200–208. Give each boundary one spacing owner and reserve the same first-row minimum even when Welcome lacks a button. |
| L2 · Low · Typography and glyphs | Standard h2 is 13px/600. Game Tracker uses 15px/700 and an extra icon for the game. The sidebar uses a 13px Lucide stroke-width 2.15, header SVG 36px with 8px padding and stroke-width 2. | `css/base.css` 4035–4054, `design-system.css` 730–749, `components.css` 534–544. Preserve optical sizing by context. Keep the same glyph across equivalent destinations. Use title and muted count for groups. |

![Phone headers for Expressions, Recordings and Game Tracker](evidence/toolbar.webp)

*Phone headers, left to right.* Expressions separates the mode, Recordings wraps everything together, and Game Tracker leaves Add Player on its own line. Use the same wrapping order regardless of which secondary action is disabled.

![Phone collisions in Public greeting and a scheduled event](evidence/inline-actions.webp)

*Welcome Flow and Events.* Fix the row's available space before reducing font size or hiding useful metadata.

### Collections and destructive scope

**H9 · High.** Bulk Add to collection silently chose `col-finals`, the first collection, when three were available. The collection trash button immediately attempted `deleteCollection`. Both requests were intercepted. [Collection removal](../../Sources/SwiftBot/Services/ExpressionVaultStore.swift#L403) removes grouping and membership references, a different consequence from deleting a backup. Reuse the [existing membership chooser](evidence/expressions-membership.webp) for bulk additions. Ask before removal and explicitly say the assets stay.

The [THE FINALS card](evidence/1440l-expressions-collections.webp) reports three emojis. [Opening it](evidence/expressions-collection.webp) gives zero visible matches. `js/views/expressions.js` 633–645, 774–785 and 1008–1014 counts live plus archived but opens only the filtered server list, with SwiftBot assets hidden. Offer “Show SwiftBot” and “View archived” with counts, preserve collection context and indicate which set is being searched. The [second server](evidence/secondserver.webp) uses preview data. Do not infer production inventory from it.

## Implementation inventory

The [stylesheet sequence](../../Sources/SwiftBot/Resources/admin/index.html#L24) is base → design-system → components → refinements → expressions. Source order matters only after specificity. A shared class exists for most recurring visuals. The weakest points are duplicated markup, component behavior and overlapping ownership.

| Priority | Duplicated or competing implementations | Consolidation boundary |
|---|---|---|
| High H5 | Switch strings at `index.html` 2982, 3826, 7263, 9555, 10215 and `switchRow` at 10802 repeatedly wrap the track without the neighboring title. | Keep native checkboxes. Standardize the existing row helper's name and description relationship. Reuse that markup in smaller switches. Editors need their own input IDs. |
| High H2/H3 | `navigableViews`, `selectView`, palette extras, preference choices and hub listeners derive different lists. `js/components/dialogs.js` traps focus, `palette.js` and `setSidebarOpen` manage their own visibility. | Keep sidebar as primary source. Add existing child routes once to the allowed set. Share only focus entry, containment and return where overlay behavior matches. |
| High H6/H9 | `js/views/expressions.js` replaces header and workspace on local changes. All replaces the entire panel. Rules updates a list. Direct fetch and channel-aware reads coexist. | Keep controls mounted, update result nodes, share a local scope transition between shortcuts and tabs. Preserve `SwiftBotAPI` stale-response guards and expose per-view read failures. |
| Medium M1/M2 | `.auto-toolbar` uses `.section-actions` and `.field-input` even though `components.css` 360–362 expects a search wrapper. `.media-filter` overrides native select geometry to 30px within 32px pill wrappers. | Use the existing filter primitives. Treat search within a game, chart or editor as scoped to its content. Retain native selection behavior. |
| Medium M3 | `gtStyleOpen` and `gametrackerPostSettings` open the same editor. `meshRunTest` and `meshHeaderRunTest` both use `h.canRun` and `runHandoverPrompt` in `swiftmesh.js` 387, 623, 752–760. | Keep a discoverable page action and a quiet contextual shortcut only if useful below the fold. Share label and disabled reason. Preserve safeguards and existing workflows. |
| Medium M4 | Generic dialog, promised confirmation, custom `confirmThen`, `confirmDelete` and an armed Memory set have divergent errors and defaults. | Retain the two shared dialog paths. Specialized consequences belong in content. Keep errors visible and allow cancellation without changing the draft. |
| Medium M5 | Analytics and Rewind define local `group` builders at `index.html` 3374, 3691. Preferences and Settings build related groups. `.ub-list`, `.ub-group-card` and `.glass` overlap in purpose. | Keep headings outside a single surface. Use the same small markup pattern. Extract a function only for truly identical repeated markup. Preserve custom charts, topology and media. |
| Medium M6 | [Gallery](evidence/components-light.webp) omits the `.section-sticky` ancestor. The Automations example title computes to 14px instead of 21px. Its button tablists generate 12 invalid-attribute and four missing-child findings. | Make the demo use the production ancestor chain and semantics. Keep the gallery page's own heading independent. Compare computed styles to one real destination. |
| Low L3 | Lucide is the active navigation library. Feature colors live in `js/components/feature-icons.js`, symbol translation in `index.html` around 1421, fallback Tabler detection at 12860. Inline SVG draws Discord branding, charts, provider marks and mesh connections. | Keep brand marks, data graphics and user content. Reuse Lucide for interface glyphs, including textual menu and reorder arrows where appropriate. Avoid a second icon renderer. |

### CSS and token evidence

**M7 · Medium.** A PostCSS pass over the five shipped stylesheets counted declarations, including nested media rules. The three literal columns count non-custom declarations containing hex or RGB functions, pixel font sizes, or pixel gap, margin and padding values respectively. Fallbacks count. These identify review areas. They do not count defects.

| Stylesheet | Rules | Declarations | Important | Color literals | Font px | Spacing px |
|---|---:|---:|---:|---:|---:|---:|
| [base](../../Sources/SwiftBot/Resources/admin/css/base.css) | 911 | 3,473 | 10 | 210 | 199 | 473 |
| [design-system](../../Sources/SwiftBot/Resources/admin/css/design-system.css) | 114 | 573 | 0 | 15 | 5 | 23 |
| [components](../../Sources/SwiftBot/Resources/admin/css/components.css) | 1,156 | 3,877 | 11 | 223 | 227 | 549 |
| [refinements](../../Sources/SwiftBot/Resources/admin/css/refinements.css) | 67 | 214 | 16 | 17 | 12 | 39 |
| [expressions](../../Sources/SwiftBot/Resources/admin/css/expressions.css) | 111 | 423 | 0 | 41 | 23 | 65 |

- **Active cascade.** `base.css` 1114 sets sticky positioning. Line 3735 resets it to static, and 4299 restyles it again. All sampled ordinary headers compute to static. [Settings scrolled](evidence/settings-bottom.webp) confirms the title leaves the viewport. Preserve static behavior during consolidation and correct the “sticky” description. A sticky product change would require separate focus and viewport testing.
- **Size conflicts.** `--text-title` is 20px while the page selector is 21px, 19px on phones. `--page-section-gap` is 20px while `.gt-shell` hardcodes 22px. `--space-5`, `--space-6`, `--text-base`, `--text-lg`, `--text-title` and `--page-section-gap` have no literal `var()` consumers in the scanned production HTML, CSS and JS. Resolve title and section tokens to the chosen values before adoption.
- **Surface scope.** `components.css` 1639–1735 deliberately remaps control variables inside opaque dialogs. `refinements.css` 3–15 repeats their background with important rules. Preserve the scoped control contrast. Move a reusable opaque surface and ink pair into theme scope for popovers. Verify both explicit and system themes. Standard panels use 16px rounding, while Overview has local 12px panels at `components.css` 1534. Keep compact Overview density intentional.
- **Inline debt.** Literal `style=` matches include 182 in the 13,854-line `index.html` and 50 in `expressions.js`. The shell contains 149 `.innerHTML =` assignments and 55 `fetch(` calls by text scan. Prefer classes for recurring widths, spacing, typography and semantic tones, especially the raw green and red in `index.html` 5045–5057. Preserve dynamic chart heights, wallpaper choices, source colors and preview values.
- **State ownership.** `js/state.js` owns shared keys and sequence tokens. `js/lifecycle.js` 63–64 mirrors the active view. `js/api.js` 32–49 uses request tokens. Actual view selection still lives in the shell. Keep feature state local, use the shared API for new reads and lifecycle cleanup for timers and audio. Activity already registers deactivation. Avoid a framework migration or a second global router.

**L4 · Low · Removal candidates, source only.** `.expr-swap-drawer`, `.has-drawer` and several drawer header/footer selectors remain in `expressions.css` although [Swap](evidence/1440l-expressions-swap.webp) uses `showModal`. Some drawer section labels are live. Other candidates include `.expr-item`, `.expr-actions`, `.expr-count` and `.an-hours` in `components.css`, historical `.cv-usage-*` and `.mesh-pair-*` in `base.css`, and voice/AI stubs in `selectView`. No admin HTML script tag loads `assets/tabler-icons.js`, but [AdminWebServer.swift](../../Sources/SwiftBot/AdminWebServer.swift#L3042) explicitly serves it. Verify external consumers, dynamic class construction, previews, packaging and runtime coverage before deletion. Keep rank sources, game art, HLS and the gallery-only table primitive. An absent literal match alone is insufficient evidence of obsolescence.

## Canonical patterns

These are proposed implementation rules for the next change. Preserve Aurora and the system font. Follow [design-system.css](../../Sources/SwiftBot/Resources/admin/css/design-system.css) for shared values and existing HTML classes. Examples below identify the strongest part of each implementation. A good visual example can still require a semantic repair.

| Pattern | Reference and contract |
|---|---|
| Page header | Commands and Settings. `.section-sticky > .section-sticky-row`, minimum 44px, 36px tile with 10px corners, 10px title gap, 21px/650 desktop and 19px at ≤880. Use a real heading for the title, one optional `.scope-pill` for meaningful scope. Keep the primary at the trailing edge. No page search or explanatory paragraph here. |
| Toolbar | Expressions `.page-toolbar` for mutually exclusive views. Place immediately under identity with a 16px region gap. One mode switch per level. Keep the Automations header grid at wide widths and its second row at ≤1080px. |
| Section header | Activity `.ub-group-head h2`. Muted 13px/600, “Title · Count” for counts and plain titles for settings. A scoped action may trail. Omit a decorative tile. Keep descriptions with their controls. |
| Search | Commands `label.search-field`, Lucide search icon, named native `input[type=search]`. One 38px border around both. Leading edge, flexible up to 360px, full row at ≤720. Preserve focus and selection through input, filtering and refresh. |
| Filters | Activity `.page-filters-stack` with `.page-filters-row`. Search → sort → other selects, then `.filter-chip` predicates. 8px inline gaps, 10px between filter rows. Use `aria-pressed` and optional count, 30px height. Move commands such as Import and Suggest renames outside the chip group. |
| Segmented and secondary tabs | Hub for roving focus. `.segmented` 38px and 10px radius for modes. `.tab-strip` 32px for a second level such as On server, Vault and Collections. Use tabs for panels, native radios for exclusive settings, pressed buttons for independent toggles. |
| Primary and secondary | Patchy Check Now / Add Target. `.primary-action` for the dominant commit, `.secondary-action` for supporting work, `.tertiary-action` for low-emphasis actions. 38px height, 10px radius, 13px/600, 16px icon, 6px icon gap. Keep one dominant action per decision area. |
| Row and icon actions | Expressions Refresh and Swap. `.mini-btn` at 32px, `.icon-btn` 32px square, 38px in header or `.is-toolbar`. Use the action and item name as the accessible name. Use `data-tooltip` for supplementary help. Keep `.is-destructive` for destructive intent. |
| Status and metadata | `js/status.js` and the SwiftMesh node list. `operationalStatusBadge` for Healthy, Degraded, Failed, Disabled, Not configured and Unknown. Include an icon and readable text. Use `.badge` for type, role, count or location. Never infer success from enabled, present or installed alone. |
| Table | [Gallery table](evidence/components-bottom.webp) for comparable flat data. `table.data-table`, proper header associations, 11.5px/600 headings, 13px cells, 8×12px padding, fine dividers and trailing actions. Sample header and body rows measure 30 and 37px. Expressions has 44px and 71px div grids with two-line content. Keep useful room for waveform and status, supply headers or named fields at every width. |
| Card and list | Settings `.ub-group-card.glass` with `.ub-row` for properties. Rules `.ub-list.glass` with `.ub-item` and `.ub-item-main` for resources. One quiet 16px-radius surface, 12px insets, fine divider, no elevation on every row. Two-line rows around 60–64px may grow. Keep the switch and secondary actions outside the main button. |
| Empty state | Activity empty result with `.ub-empty-title` and `.ub-empty-sub`. Use `.ub-empty-actions` for a relevant reset or first action. A quiet single line is enough for no history. Never display “none” while a read is pending or failed. |
| Form section | Settings structure and Welcome's contextual preview. Label above or beside every field, 38px `.field-input` / `.field-select`, one chevron, multiline `.field-textarea`. Use immediate named switches with saved/error feedback, explicit Cancel/Save for drafts. Preserve searchable Discord pickers. |
| Modal | [Rule editor](evidence/1440l-automations-edit.webp) and [phone variant](evidence/390d-automations-edit.webp). `showModal`, opaque `--dlg-bg`, 18px radius, 440/580/820px small/default/wide maximums. Scroll body, visible footer, supporting actions leading and Cancel then commit trailing. Keep dedicated wide post preview when needed. |
| Confirmation | `confirmDestructive` for standalone irreversible operations with inline errors. `confirmDialog({destructive:true, ...})` for a second layer preserving an editor. Name the object, scope, consequence and actual verb. Cancel is safe on Escape and initial keyboard activation. Disable only while in flight. |
| Inline notice | Overview attention row for actionable conditions, `.ac-note` for nearby editor guidance and the existing save status live region for transient success. Give failures a persistent message and read retry where appropriate. Reserve the connection banner for whole-session issues. |

### Layout archetypes

Read each row from left to right in display order. Use the existing six regions, omitting unused ones. Let the shell own the gutters. Use 16px between adjacent page regions, 20px between groups and 8–12px inside them. At 1440 the measured main area is 1133px wide. At 390 it is 352px with 16px left inset. These measurements include the shell's scrollbar reservation and should not become fixed page widths.

| Family | Destinations | Composition and justified exceptions |
|---|---|---|
| Overview and dashboard | Overview, Analytics, Rewind, SwiftMesh | Identity → optional period → metrics → attention or main chart → drill-down. Overview can greet, Rewind can lead with Replay, topology needs a diagram and node list. Reuse metric typography and tabular figures. |
| Collection management | Activity, Commands, Expressions, Patchy, Lookup, Recordings library | Header and global actions → optional mode → optional summary → filters → groups/table/media. Keep Vault subnavigation and local bulk bar adjacent to results. Use poster tiles for game discovery. |
| Feature configuration | Settings, Preferences, Announcer, Game Tracker, delivery sections | Identity → relevant runtime summary → named groups → editable rows and contextual dialogs. Preserve configuration scope and the distinction between local browser and shared settings. |
| Detail and inspection | Clip player, game detail, permissions, report, member Replay, node details | Back/close and item identity → primary content → related information and context-specific actions. Keep suggestion search local. Scope preview styling to the preview. |
| Workflow and automation | Hub including all five tabs, Sweep, rule and post editors | Stable identity and contextual actions → summary → optional filters → ordered steps or rules → history. Keep validation, simulated output and actual execution clearly distinct. |

Sign-in, the member launcher and Standby are separate shells with different permissions. Keep their limited navigation and reuse applicable semantics. Never introduce administrative controls to achieve visual parity.

## Accessibility

Evaluated against [WCAG 2.2](https://www.w3.org/TR/WCAG22/) A and AA with axe-core 4.14.1, computed CSS, element rectangles and keyboard interactions. [Per-screen results and exact selectors](EVIDENCE.md#accessibility-triage) distinguish automated findings from manual review. Repeated nodes are not independent root causes.

### H8 · High · Contrast and non-color cues

![Light and dark SwiftMesh map with low-contrast roles and faded disconnected peer](evidence/roles.webp)

| Sample | Light | Dark | Repair |
|---|---:|---:|---|
| SwiftMesh Ownership / Primary | 1.87 / 1.84 | No automated flag | Keep node color on decoration. Use readable role ink on its tint. |
| Standby connected / disconnected | 3.06 / 1.92 | 4.03 / 2.29 | Remove parent text opacity. Increase 9px role text to the existing caption scale. |
| Disconnected text | 2.61 | 3.42 | Use an explicit disconnected label and accessible secondary ink. |
| [Patchy editor](evidence/1440l-patchy-edit.webp) Healthy pill | 2.98 | Unmeasured | Replace light `#1f9d3a` on `#dff0e4` with tested semantic text. |
| Expressions normal menu labels | Visible | 1.00 | Fix the inherited surface and foreground together. See H1. |

Ratios are relative to 1. Values use axe's computed colors except the white-on-white menu, calculated from its resolved pair. The map uses inline `--role` values and `.mesh-node.is-off` opacity at `css/base.css` 1862–1875. Test ordinary text at ≥4.5∶1, large text at ≥3∶1 and essential control/state boundaries at ≥3∶1 against their adjacent colors. Check translucent panels over the actual wallpaper. [Text contrast](https://www.w3.org/TR/WCAG22/#contrast-minimum) and [non-text contrast](https://www.w3.org/TR/WCAG22/#non-text-contrast) need separate checks.

On the phone, `.ub-item-status` for the failing GitHub target is 7×7px with empty visible text and a title of “Failed: rate limited”. A hover title cannot carry that information on touch. Keep “Failed” visible, with the reason available inline or via a named detail action. Use the same treatment for Lookup and never dim a whole row that is still interactive.

### Keyboard, focus and semantics

| Priority | Evidence | Repair and verification |
|---|---|---|
| H3 · High | At 390 the first Tab focused closed `#sidebarClose` at x=−63…−33. Opening the [drawer](evidence/drawer.webp) kept focus on Open menu, then Tab reached Log out behind it. Escape closed it without returning focus. `index.html` 13378–13404. | Use `inert` on the closed mobile drawer, remove it for the desktop sidebar. On open focus the current item, constrain Tab while overlaid, restore on dismissal or focus the selected page heading. Test across 880px. |
| H3 · High | The [palette](evidence/1440l-overview-palette.webp) declares a modal dialog. Shift+Tab reached the weekly metric behind it. Escape handling is attached to the input. `js/components/palette.js` 73–134. | Retain arrow navigation and Enter. Contain Tab, close the top layer on Escape, return focus on dismissal. For navigation, announce the new heading. |
| H1/H9 · High | Expressions has click-only collection divs with tabIndex −1 and nested trash buttons. Enter on Insights and Space on Vault did nothing. More actions returned focus to body. `role=menu` wraps ordinary buttons and a link. | Use native buttons for the main card, with delete as a sibling. Give the expander a row-specific name and `aria-expanded`. Prefer a simple disclosure of buttons and link unless full menu interaction is implemented. Restore focus on Escape and after rerenders. |
| H5 · High | 28 unnamed checkboxes and one unnamed select across seven landing views. Scoped checks returned 11 name/label findings in Edit Automation, 19 in the event editor, five in Sweep, three each in Announcer and Patchy and one in Welcome's safety gate. | Use stable unique IDs, `for` or `aria-labelledby`, and optional `aria-describedby`. Verify the accessible name and state of each switch and every repeated step. Check the [repair list](EVIDENCE.md#name-and-label-repair-list). |
| M8 · Medium | Analytics and Recordings put `aria-selected` on plain buttons in tablists. The gallery repeats this. Expressions re-creates the tabs on click, with no arrow behavior. Its filter chips lack the pressed state used in Activity. | Follow the hub's arrow/Home/End handling for real tabs. Pair each tab and named panel, maintain roving tabindex and bring the active tab into view. For period and preference choices use radios or an appropriate button group. |
| M9 · Medium · Review | axe flagged label-in-name mismatches on several row buttons. “Edit NVIDIA” contains the object title but suppresses the other visible row text. The Overview launcher reads “Jump to…” visually and “Search sections” programmatically. | Align the launcher wording. For rows, name the main action from the visible title and describe supplemental data separately. Check voice activation and screen reader output before treating every flag as a violation. |
| M10 · Medium · Review | Expression checkboxes measure 17×17px and Suggest rename is 13px high. Preferences swatches are 26px, switch labels are styled at 42×25px. | Provide at least 24×24px targets or verify the [spacing and other exceptions](https://www.w3.org/WAI/WCAG22/Understanding/target-size-minimum.html). Expand transparent hit areas first. Measure the actual label as well as the input, including at touch widths. |

**Positive controls.** Shift+Tab stayed in the rule and Swap dialogs. Escape restored the launching row or Swap button. Clear log also returned focus. A 2px keyboard outline appeared on the hub and Commands switch input. [Chart focus](evidence/analytics-chart.webp) revealed values. The [hovered Swap action](evidence/expressions-hover.webp), disabled Add Player and selected rows provide useful comparisons. Verify contrast separately for hover, focus, active and disabled text. Keep disabled rule descriptions readable.

**M11 · Medium · Motion and reflow.** Overview reported zero running animations after settling with reduced motion enabled. `index.html` 1706–1714 and `components.css` 389, 2244–2248 implement suppression. The simulator still requests smooth scrolling explicitly at 5070 and 5092 (*source only*, visible impact unconfirmed). Respect the resolved preference for scripted motion. Retest Replay timing and topology transitions. At 320px the main scroller exceeded its width on Overview, Analytics, Rewind, Patchy and Lookup by 10, 35, 30, 31 and 12px respectively. See [individual captures](EVIDENCE.md#destination-captures-and-measurements). Check flexible tracks and long labels before allowing horizontal scroll outside inherently two-dimensional content. Include [keyboard](https://www.w3.org/TR/WCAG22/#keyboard), [focus order](https://www.w3.org/TR/WCAG22/#focus-order), [reflow](https://www.w3.org/TR/WCAG22/#reflow) and [name, role, value](https://www.w3.org/TR/WCAG22/#name-role-value) in manual review.

## Roadmap

Keep changes small enough to review the impact of each shared fix. These are suggested implementation batches. No remediation is included in this audit.

| Order | Priority and owners | Scope and exit criteria |
|---|---|---|
| 1 | Critical C1, High H9 · Expressions and dialogs | Add a local confirmation guard and selection transition before changing appearance. Cover both kinds, summary card versus tab, selected hidden items, collection choice and failure. Zero mutation requests before approval or after Cancel. Exactly one approved request with the reviewed IDs. |
| 2 | High H1, H7, H8 · Expressions CSS, row primitives, SwiftMesh | Restore visible popovers, action placement, outcome text and semantic color pairs. No clipping, badge collisions or color-only responses. Test long names, inactive rows and the last visible row in light and dark. |
| 3 | High H2, H3, H5 · Router, hub, palette, drawer and form owners | Fix child route registration and input replacement. Contain overlay focus. Repair switches and editor fields using the selector list. Keyboard-only completion with reversible Escape, valid Back/Forward state and zero unresolved name failures in the tested scopes. |
| 4 | High H4, H6 · Collection, media and workflow owners | Constrain grids, distinguish failed reads from empty lists, and finish simulation rendering. Retry is accessible without a page reload. Simulated 503s cannot masquerade as zero records. Test 320px and zoom, 1024px with sidebar, and both member layouts. |
| 5 | Medium M1–M11 · Shared controls and gallery | Make gallery examples faithful first. Migrate filters, headers, segmented semantics, notices, confirmations and group spacing in small families. Compare each migrated page against Commands, Activity or the hub in both themes. Retain device-specific layouts. |
| 6 | Low L1–L4 · Documentation, icon and CSS owners | Align written values and navigation. Verify dead-style candidates with state coverage before pruning. No missing packaged assets, unexpected appearance changes, unrelated XcodeGen drift or new dependencies in the app. |

## Enforcement

1. **One reference per decision.** Keep [WEBUI_DESIGN.md](../WEBUI_DESIGN.md) for intent and examples, `css/design-system.css` for shared values, [the development gallery](../../Tools/AdminPreview/components.html) for specimens, and feature styles for layout. Keep `base.css` responsible for the shell, wallpaper and themes. Route fixes through current controllers and `js/components/`. Avoid a new UI framework, generator or catch-all override file.
2. **Correct the docs alongside future implementation.** The navigation list omits Expressions, the structure diagram misses current files, and `AI_CONTEXT.md` still has legacy rule and ownership references. The WebUI typography table specifies 14–15px section headings while its page anatomy and live groups use 13px. The guide mentions both 48 and 44px hub headers, and 20–22 and 18px dialogs. Adopt the measured 44px minimum, 13px groups and 18px dialogs. Describe static scrolling accurately. Explicitly preserve the five groups and Preferences footer. Treat native SwiftUI dimensions as a separate platform baseline.
3. **Exercise the actual gallery.** Keep `/components` under `Tools/AdminPreview` and outside the bundle. Use the production header wrapper, active and off rows, long titles, a compact action, equivalent filter sets, editor and nested confirmation. Include a real first/last-row menu, sample mobile wrapping and failure text. Test Light, Dark and System explicitly. The gallery initially selects Dark independently of the OS.
4. **Strengthen [the Node tests](../../Tools/AdminPreview/webui_unit_tests.mjs#L161).** Existing checks search strings and reject a few exact selector spellings. They cannot detect extra specificity, overlapping rectangles, unloaded controls or lost focus. Add a small development-only DOM suite and parse changed CSS rules in CI. Flag new feature-level primitive redefinitions, ID-scoped field overrides, literal semantic colors, layout `style=` attributes and `!important` additions. Allow documented chart variables, provider artwork and scoped previews. Compare to a baseline so unrelated historic debt does not block a fix.
5. **Run visual checks on pull requests.** Use fixed fixture dates, stable IDs, local image replacements, deterministic time zone, pinned browser and font environment, reduced motion and explicit ready conditions. Start with Chrome at 1440 and 390 in both appearances, 320 and 1024 for reflow, plus WebKit for overlay and keyboard paths. Probe both sides of 820, 880 and 1080 when responsive rules change. Capture diffs for the affected route, the gallery and one peer using each touched primitive. Require human review of changed baselines. Do not accept today's broken states as reference images.
6. **Keep browser tests separate from publishing.** [screenshots.mjs](../../Tools/AdminPreview/screenshots.mjs) captures showcase images into website assets. A regression runner should write to temporary artifacts. Keep [AdminWebCopyTests](../../Tests/SwiftBotTests/AdminWebCopyTests.swift) for packaged resources. Retain checks for one active main landmark, correct overlay visibility, role restrictions, safe media handling and lifecycle cleanup on navigation.

### Minimum browser assertions

| Exercise | Assertion |
|---|---|
| Navigate via sidebar, drawer, palette, hashes, reload and history | Same active route, sidebar parent, selected tab, title and panel. A closed drawer has no tab stops. An open overlay contains focus. |
| Type with a delay, then edit in the middle | Full query, unchanged input node, caret in place, filtered rows and count updated. Include All and the Expressions search, which currently restores the caret to the end. |
| Inspect at each width | Measure `.content` and `#memberHome` as well as the document. Compare badge and action rectangles, menu bounds and visible focus. Allow only deliberate local scrollers. |
| Delay or reject one read, then retry | Announced loading, local error with recovery, existing data marked stale where applicable, then populated or genuinely empty. Never retry a mutation automatically. |
| Select, filter, change scope, open Delete, press Escape | Intercept every action request. Assert none escaped, selection and focus remain coherent, and the next scope has no stale IDs. Use synthetic fixtures for an approved success and failure. |
| Compare component states | Test resting, hover, keyboard focus, selected, pending, disabled, destructive and validation error. Run axe after opening each dialog and menu, then manually check contrast over glass. |
| Open and leave a feature | No page errors, duplicate polling or retained playback. Revisit before a delayed response resolves. The current view and focused input must survive. |

**Proposed addition to the existing WebUI paragraph in AGENTS.md**, for a later implementation PR

> Identify a peer page using the same layout before editing. Reuse the existing region and control classes. Document any exception with the user task that requires it. For shared changes, show the gallery and a peer route in light and dark at desktop and phone widths. Exercise real typing, keyboard focus, narrow layouts and any destructive flow with intercepted fixture requests. Include the relevant screenshot diff and test results.

### Reproduce this review

Run these in separate shells from the repository root. Use the preview's local admin fixtures only. The second instance serves the read-only role.

```sh
PORT=49271 node Tools/AdminPreview/server.js
STANDBY=1 PORT=49272 node Tools/AdminPreview/server.js
```

Visit `http://127.0.0.1:49271/`, `/components` on the same origin, and `http://127.0.0.1:49272/`. The preview's `/auth/discord/login?as=member` changes its in-memory session across tabs. Use a separate preview or run member checks last. For H6, hold one matching GET pending, then fulfill it with a 503 JSON error. Test `/api/commands`, `/api/automations?category=automation`, `/api/activity` and `/api/expressions` individually. For C1/H9 install a browser route intercept on `/api/expressions/action` **before** clicking. Record the proposed action, count and scope, and fulfill locally without forwarding.

**Validation on the audited snapshot.** All seven Node tests and all eleven targeted Xcode tests passed. The latter built the Debug target with existing lint warnings. Passing these suites did not catch the browser defects above. The full native test suite was outside the scope of this documentation-only audit.

```sh
node --test Tools/AdminPreview/webui_unit_tests.mjs
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug -destination 'platform=macOS' test -only-testing:SwiftBotTests/AdminWebCopyTests
```
