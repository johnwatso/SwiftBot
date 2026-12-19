# Astra WebUI review

19 December 2026 · working tree against `1d72dbe8`

## Progress

- [x] Read the brief, reference PNG, architecture, audit and design guidance. Record routes and capture the original UI before implementation.
- [x] Refine Aurora, navigation, selection, shared inspector and development gallery. Preserve five stylesheets and the existing script list.
- [x] Compare Sweep against the reference. Exercise schedules, drafts, dismissal, simulation, independent switches and reporting.
- [x] Review Activity, the five Automations tabs, execution details and both Expressions modes.
- [x] Review dashboard, collections, configuration, media, member, account, sign-in and conditional node roles.
- [x] Check light and dark desktop and phone pairs, tablet overlays, 320px reflow, keyboard, touch, motion, refused writes and recovery.
- [x] Run contract, drift, browser, performance and native packaging checks. Record results in the design guide and roadmap.

## Reading the evidence

Each link shows **before on the left, after on the right**, Light above Dark. All main routes were reviewed at 1440 and 390 CSS pixels in both appearances. The links select a representative size per route. The complete local review contains 326 captures per revision and 163 comparisons, including editors, partial errors, recovery and alternate layouts. The isolated preview used the same synthetic clock, data, browser and capture scripts for both revisions. External images were stubbed and writes were intercepted.

**Sweep** · [Closed](evidence/astra/sweep-1580.webp) · [Review](evidence/astra/review-1580.webp) · [Landscape tablet](evidence/astra/review-1024.webp) · [Portrait tablet](evidence/astra/review-768.webp) · [Phone](evidence/astra/review-390.webp) · [320px](evidence/astra/sweep-320.webp)

The original suggestion opened the full editor immediately. The original Activity feed had no detail view, so the left image shows the same failure in context. The old gallery sample opened a modal directly. The new one opens a review first. The Rules timeline already had structured execution data and an inline disclosure. Its expanded steps stay beside the selected run.

## Route review

| Destination and evidence | Layout peer | What changed or justified keeping the layout |
|---|---|---|
| [Drawer](evidence/astra/drawer-390.webp) | Sidebar | Kept five groups, scrolling navigation and pinned account controls. Matched tiles and the active destination across widths. |
| [Command palette](evidence/astra/palette-1440.webp) | Drawer | Matched glyphs and prevented a second overlay above modal detail. Search and shortcuts remain available in the workspace. |
| [Overview](evidence/astra/overview-1440.webp) | Analytics | Kept the existing prioritised attention list and dashboard drill-downs. Refined greeting and group contrast over Aurora. |
| [Activity](evidence/astra/failure-1440.webp) | Recent runs | Separated time, outcome and context. Kept red failed titles, independent filters, search, export, pagination and refresh. The inspector follows the event through reordering and log rotation. |
| [Analytics](evidence/astra/analytics-390.webp) | Overview | Kept period switching, units and full-width charts. Checked stat wrapping and narrow controls. |
| [Commands](evidence/astra/commands-1440.webp) | Patchy | Preserved the two-column catalogue where space permits and single-column rows on phones. Checked search, master switch and link watcher. |
| [Automations · All](evidence/astra/all-1440.webp) | Rules | Removed a repeated total and kept type counts, search and category routing. |
| [Automations · Rules](evidence/astra/automations-1440.webp) | Activity | Kept a stationary tab strip, clarified trigger summaries, and aligned switches and outcomes. |
| [Rules · Recent runs](evidence/astra/run-details-390.webp) | Sweep history | Expanded the failed execution. Context, step results and diagnostics remain on demand with a visible clock and status. |
| [Moderation](evidence/astra/moderation-1440.webp) | Rules | Replaced the repeated category with trigger context. Applied the shared event layout to the distinct enforcement audit. |
| [Welcome Flow](evidence/astra/welcome-390.webp) | Rules | Kept ordered join and leave steps, test action and editor. Checked switch spacing beside long labels. |
| [Events](evidence/astra/events-390.webp) | Rules | Fit the fifth tab on small phones. Verified the scheduled event, announcement editor and empty history. |
| [Rule builder](evidence/astra/automations-editor-390.webp) | Welcome editor | Reused editor switches and sentence-case headings. Checked validation, embedding, keyboard focus and simulation. |
| [Announcer](evidence/astra/announcer-editor-390.webp) | Lookup editor | Kept channel and voice editors, previews and connection feedback together. Checked narrow actions, cancellation and retained input after refusal. |
| [Expressions · Emojis](evidence/astra/expressions-1440.webp) | Soundboard | Aligned capacity, guidance, destinations, search and actions. Checked gallery, list, Vault, collections, submissions, discovery and bulk selection. |
| [Expressions · Soundboard](evidence/astra/soundboard-1440.webp) | Emojis | Resolved a 24–40px shift from the tracking note. Checked geometry while switching with a live selection, audio, imports and swap confirmation. |
| [Game Tracker](evidence/astra/gametracker-390.webp) | Patchy | Kept Players, Games and Defaults, separate provider state and posting options. Checked long names, refused changes and editor recovery. |
| [Patchy](evidence/astra/patchy-1440.webp) | Lookup | Grouped targets keep failure status, last check and switches together. Tested retry, draft retention and colour choice focus. |
| [Sweep · Channels](evidence/astra/sweep-390.webp) | Patchy | Grouped rule names, schedules and independent actions. Stacked Run and enable controls on narrow rows. Moved Scan channels and the last scan beside Suggestions. |
| [Sweep · Analysis](evidence/astra/sweep-analysis-1440.webp) | Channels | Preserved stale, failed, unavailable and rescan states plus daily analysis. A scan revision invalidates outdated suggestions with a notice. |
| [Sweep · History](evidence/astra/sweep-history-390.webp) | Recent runs | Kept report access and distinguished scan data, simulation candidates, protected messages and confirmed live results. |
| [Lookup](evidence/astra/wikibridge-390.webp) | Patchy | Preserved search and matching in the game editor. Verified the destination picker, default game and inline links settings. |
| [Integrations](evidence/astra/integrations-1440.webp) | Settings | Kept provider state distinct from enabled switches and Mac-only setup. Checked Highlighter configuration and refused writes. |
| [Recordings](evidence/astra/player-1440.webp) | Member Clips | Kept the player and queue full width. Checked Recent, Games, missing previews, seeking, retry and playback after leaving and returning. |
| [Rewind](evidence/astra/rewind-390.webp) | Replay | Wrapped the busiest date instead of clipping it. Kept timeline controls, replay and posting confirmation. |
| [SwiftMesh](evidence/astra/swiftmesh-390.webp) | Overview | Kept the topology and role labels visible. Checked health, pairing, freshness and conditional controls. |
| [Standby](evidence/astra/standby-1440.webp) | Worker | Updated the read-only material and role summary. Checked refresh and ownership guidance. |
| [Worker](evidence/astra/worker-390.webp) | Standby | Verified Primary ownership, recording availability and the absence of mutation controls. |
| [Settings](evidence/astra/settings-1440.webp) | Preferences | Kept grouped Mac settings, access permissions, private configuration and the existing `#aibots` alias. |
| [Preferences](evidence/astra/userprefs-390.webp) | Settings | Kept appearance, density and accent previews. Wrapped passkey management to eliminate a 2px overflow at 320px. |
| [Sign-in and expiry](evidence/astra/expired-390.webp) | Member shell | Unified materials and type. Checked session notice, fixture passkeys, cancellation and sign-out refusal. |
| [Member home](evidence/astra/member-1440.webp) | Sign-in | Kept account controls and member-only tiles isolated from admin navigation. |
| [Member Replay](evidence/astra/replay-390.webp) | Rewind | Kept server and period controls, personal totals and retry in context. |
| [Member Clips](evidence/astra/clips-games-390.webp) | Recordings | Checked Recent, Games, pagination, playback cleanup and Back. |
| [Member Expressions](evidence/astra/member-expressions-390.webp) | Expressions | Checked the server selector, vote control and member submission with no admin controls. |
| [Component gallery](evidence/astra/gallery-detail-1440.webp) | Sweep review | Added working grouped rows, detail, event, settings and failure examples. The preview remains development-only. |

## Decisions and limits

The wide reference guided the floating sidebar, flexible workspace and near-opaque inspector. The shipped type scale and 36px tiles remain in place. The workspace reclaims the inspector width on close. The detail becomes modal below 1200px and fills the phone at 640px and below. See [layout guidance](../WEBUI_DESIGN.md#choosing-the-right-layout).

SwiftBot’s actual controls, counts and protection rules take precedence over illustrative artwork. Pinned messages and reactions stay protected. **Continue to editor** carries the name, schedule and applicable keep count into validation. Selecting a suggestion performs no write. Live activation still requires simulation and confirmation. Review drafts last for the current session and scan revision. No new visual exceptions or guard changes were required.

Browser viewports and emulated touch cover tablet and phone use. A physical iPad, its software keyboard, real Discord delivery and live failover were outside this fixture run. Fixture artwork includes placeholders and the playback sample is synthetic. No release metadata, native UI, service contracts or deployment changed.

## Verification

| Check | Final result |
|---|---|
| Node WebUI contracts and drift | 18 passed. The separate drift command passed with no new exceptions. |
| Browser and performance suite | 282 passed in Chromium and WebKit, zero skipped. Includes 14 new workflow cases across both engines. |
| Cold Overview and navigation | 12 API reads, 30 scripts, no duplicate reads, zero remaining Overview timers, median retained node and listener deltas both zero. |
| Screenshot pairing | Standard and supplemental scripts passed on both revisions. Strict comparison produced 163 Light and Dark pairs. 42 representative comparisons accompany this report. |
| Xcode Debug and AdminWebCopyTests | Build succeeded and all 11 tests passed. |

An earlier WebKit manual trim run timed out while waiting for the waveform. The targeted retry and complete rerun passed with the original timeout and assertions. The earlier reflow and focus failures were reproduced, fixed and retested.

Use [the review commands](../WEBUI_DESIGN.md#visual-review-for-shared-changes) with fresh output folders and the same `astra-visual.cjs` supplement in both trees. The supplementary captures include the two tablet orientations, wide and narrow review, failed Activity detail, both member Clips layouts, role changes, editors and the gallery. The strict comparison matched all 326 names and both appearances. Changes are for human review. No approved baseline was replaced.

- **Inspector and navigation** — verified the 1200px dock boundary, the 640px phone boundary and both sides of 820, 880 and 1080px. A delayed read originally replaced a focused suggestion between Tab and Enter. The route now uses the bootstrap snapshot on first entry and restores keyboard focus by key after later refreshes. Denied reads clear private rows and controls. Network errors keep the previous snapshot with a stale notice. Both paths offer a read-only retry.
- **Interaction** — tested keyboard activation, focus containment, Escape and restoration, typing, simulated touch, history, session expiry and live selection changes. System appearance followed Light and Dark with Compact, Comfortable and Spacious density. Additional probes used purple, green and teal accents, alternate wallpapers, reduced motion, 2× Chromium page scale and an unsaved editor resized from 320 to 1440px.
- **Retention** — after two warm-up cycles, 12 additional round trips between the two inspectors returned Chromium to 3,120 DOM nodes and 128 listeners after settling and garbage collection. Activity polling stopped on exit. A cold Sweep deep link made one Sweep GET.
- **Native packaging** — the SwiftBot macOS Debug build succeeded. All 11 `AdminWebCopyTests` passed. A recursive comparison found no differences between the source admin directory and the copy inside the built app.
