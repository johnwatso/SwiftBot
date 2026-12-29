# SwiftBot WebUI Design System

> **Companion to [`Documentation/DESIGN.md`](DESIGN.md).**  
> `DESIGN.md` remains the authoritative foundation for the native macOS application and SwiftBot's overall product philosophy. This specification extends that foundation to the browser-based Admin WebUI (`Sources/SwiftBot/Resources/admin/index.html`) and Standby WebUI (`Sources/SwiftBot/Resources/admin/standby.html`).

---

## 1. Shared Design Philosophy

SwiftBot's WebUI is a calm, operational remote administration interface for a native macOS Discord bot. It should feel like a refined, modern Apple-ecosystem web application—combining the restraint and clarity of **Apple Human Interface Guidelines**, the predictable controls and accessibility of **Microsoft Fluent Design**, the typographic precision of **Linear**, the approachable infrastructure visibility of **UniFi**, and **Discord's** familiar mental models for servers, channels, roles, and members.

### Relationship Between Native macOS and WebUI
- **Shared identity, web-native ergonomics:** The WebUI inherits SwiftBot's Aurora warmth, semantic status colors, quiet glass surfaces, and direct operational copy without awkwardly imitating SwiftUI controls in HTML.
- **Division of responsibility:** The native macOS app owns host-level setup, Keychain credentials, local storage, and SwiftMesh pairing. The WebUI owns day-to-day Discord administration, automations, moderation, analytics, recordings playback, and remote monitoring.
- **Restraint over ornament:** Preserve the soft Aurora backdrop and quiet frosted surfaces; avoid distracting animated background icon streams or promotional hero blocks behind operational data.

---

## 2. Typography Hierarchy

Use the platform system font stack (`-apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", sans-serif`) with monospaced digits (`font-variant-numeric: tabular-nums`) for all live metrics, timestamps, durations, and counts.

| Role | Size / Weight | Line Height | Usage |
|---|---|---|---|
| **Hero / Greeting** | `28–30px` / `700` | `1.15` | Overview greeting, Standby status title |
| **Page Title** | `21px` / `650` (`19px` at `≤ 880px`, token `--text-title`) | `1.2` | Page header `h1.section-mini-title` (a real heading, `tabindex="-1"` so navigation can focus it) |
| **Section Heading** | `13px` / `600`, muted | `1.35` | Group headings (`ub-group-head h2`, `Title · Count`) |
| **Row / Card Title** | `14px` / `600` | `1.35` | List rows, rule titles, modal section titles |
| **Body / Description** | `13px` / `400` | `1.45` | Subtitles, operational copy, helper text |
| **Metric Value** | `22–26px` / `650` | `1.15` | KPI values (`tabular-nums`, thousands-formatted) |
| **Caption / Badge** | `11–12px` / `600` | `1.3` | Status pills, sidebar group headings, timestamps |
| **Code / Token** | `12px` mono / `500` | `1.35` | Slash commands, variable chips, diagnostics |

---

## 3. Spacing, Surface & Radius Tokens

### Spacing Scale
- `4px` (`xs`) — tight icon-to-label or badge gaps
- `8px` (`sm`) — inline control gaps, compact row spacing
- `12px` (`md`) — standard padding inside inset rows and tiles
- `16px` (`lg`) — default card padding and grid gutters
- `16px` (`--page-region-gap`) — after a summary strip or filter row, before the first section
- `20px` (`--page-section-gap`) — default spacing between sections. Use `.gt-shell` (grid gap) or `.page-section` (top margin) for a section that follows another region in the same flow.

### Density
Preferences → Appearance → Density changes spacing immediately. The browser remembers the choice for each account. Reset to defaults selects Comfortable. Settings is the layout peer. Preferences and the component gallery reuse the Theme tiles with miniature lists showing three, four or five rows. The radio group has one tab stop and supports arrow keys, Home and End.

| Density | Row padding | Card and list inset | Summary padding | Section gap | Sidebar row height | Desktop page inset |
|---|---|---|---|---|---|---|
| Spacious | 12px | 20px | 14px | 28px | 42px | 32px |
| Comfortable (default) | 8px | 16px | 10px | 20px | 38px | 24px |
| Compact | 4px | 12px | 6px | 16px | 34px | 18px |

Use `--row-padding` and `--summary-padding` for vertical padding, `--list-inset` for card padding and horizontal list insets, and `--page-section-gap`, `--sidebar-row-height` and `--page-inset` for layout. All live in `design-system.css`. Keep the 16px gap after page headers, summaries and filters. Typography, form controls and focus rings stay the same size.

At widths up to 880px the drawer layout keeps 16px page gutters. At widths up to 640px Spacious also keeps 16px card and list insets so labels have room beside row actions.

Commands combines the global switch and count in the page summary. Its catalogue uses two columns when it has at least 920px of its own width, with keyboard focus moving across each pair. Activity keeps short details beside their titles on desktop and stacks the timestamp and outcome on phones. Expressions puts static and animated capacity side by side when both fit.

Expressions uses the same header, capacity summary, destination tabs, filters and selection toolbar for emojis and sounds. The layout picker uses the shared segmented control and account preferences. Grid and list share one asset renderer and menu. The list reflows within the available content width, including when the sidebar is open. On phones the destinations scroll within the tab strip and the search field keeps its standard full width. When expanding the result set, preserve keyboard focus and keep hidden selections out of pending writes. See [Expressions](EXPRESSIONS.md) for recommendation and voice tracking limits.

Keep the library aligned with Recordings. On phones, place the preview alongside selection and item actions. The compact destination picker uses the same mounted tabs as the full strip and shows pending reviews. Slot bars encode usage, with used and free counts visible. For sounds keep the full timeline, **Move selection** range and precise time fields together. **Raw** and **Edited** share one keyboard stop alongside Play. Keep server publication and private Vault storage explicit in the footer, even when the editor body scrolls. Confirm before replacing or skipping edited work. Verify the saved sample boundaries as well as the waveform.

### Surface Hierarchy
1. **Canvas / Wallpaper:** Aurora (default) or user-selected wallpaper in Light or Dark appearance.
2. **Primary Panel (`.glass` / `.ub-group-card` / `.ub-list`):** Quiet frosted surface with `1px` hairline border (`var(--glass-stroke)`) and subtle elevation shadow.
3. **Inset Row / Tile:** Subtle contrast layer (`rgba(128,128,128,0.06–0.10)`) used for repeated list items, metric tiles, or grouped settings rows.
4. **Dialog / Modal Surface:** **Always opaque** (`var(--dlg-bg)`) over a dimmed, blurred scrim (`var(--dlg-scrim)`). Never use translucent modal bodies that allow underlying page text to bleed through form inputs or previews.

### Border Radii & Dividers
- Badges & pills: `999px` (capsule) or `6px` (compact tags)
- Inputs, selects, buttons: `10px`
- Inset tiles & rows: `10–12px`
- Section panels & cards: `16–18px`
- Dialogs / modals: `18px` (`--dialog-radius`)
- Dividers: `1px solid var(--glass-stroke)` (hairline, never heavy opaque borders)

---

## 4. Colour Tokens & Appearances

Support **System**, **Light**, and **Dark** appearances seamlessly alongside the **Aurora** backdrop.

| Semantic Token | Light Mode | Dark Mode | Meaning |
|---|---|---|---|
| **Primary Text** | `#1d1d1f` | `rgba(255,255,255,0.94)` | Primary labels, values, headings |
| **Secondary / Muted** | `rgba(0,0,0,0.58)` | `rgba(255,255,255,0.64)` | Descriptions, metadata, timestamps |
| **Accent** | `#007aff` (or user accent) | `#0a84ff` (or user accent) | Primary actions, active nav, focus rings, tints |
| **Accent ink** (`--accent-ink`) | accent at OKLCH lightness ≤ 0.40 | accent at lightness ≥ 0.82, chroma ≤ 0.14 | Accent-coloured *text*: active tabs and chips, accent badges, in-app links. Raw `var(--accent)` text fails 4.5:1 on dark glass and on accent tints |
| **Healthy** | `#248a3d` / `#30d158` | `#30d158` | Enabled and operating normally |
| **Degraded** | `#b25000` / `#ff9f0a` | `#ff9f0a` | Operating with reduced functionality / warning |
| **Failed** | `#d70015` / `#ff453a` | `#ff453a` | Unable to perform expected operation |
| **Disabled** | `rgba(0,0,0,0.42)` | `rgba(255,255,255,0.45)` | Intentionally switched off |
| **Not configured** | `#0071e3` / neutral outline | `#64d2ff` / neutral outline | Optional setup not yet completed |
| **Unknown** | `rgba(0,0,0,0.45)` | `rgba(255,255,255,0.48)` | Status cannot be established / stale |

---

## 5. Operational Status Taxonomy

Every service, rule, target, and cluster surface **must** use the six canonical semantic states and **separate configuration state from runtime health**:

| Status | Visual Treatment | Rules |
|---|---|---|
| **Healthy** | Green dot + `check-circle-2` | Enabled and functioning normally. |
| **Degraded** | Amber dot + `alert-triangle` | Running with partial issues, warnings, or reduced capacity. |
| **Failed** | Red dot + `circle-alert` | Last check/run failed or critical dependency is broken. **Never show a green "Active" badge on a failing item.** |
| **Disabled** | Neutral muted dot + `pause-circle` | Intentionally switched off. Never styled as an error. |
| **Not configured** | Neutral/info badge + `sliders-horizontal` | Optional service not yet configured. Never styled as unhealthy. |
| **Unknown** | Neutral dashed/muted + `help-circle` | Live status unavailable or stale. Never represented as success. |

- Always pair status colour with a **text label and/or icon**—never colour alone.
- A disconnected SwiftMesh peer must not mark the active bot owner itself as unhealthy; separate node health from peer availability.

---

## 6. Iconography

- **Single library standard:** Use **Lucide** icons (`data-lucide`) consistently across the sidebar, sticky page headers, cards, buttons, and modals.
- **1:1 navigation parity:** Every navigation destination must use the **same icon** in the sidebar, page header, mobile drawer, and `⌘K` command palette.
- **No misleading affordances:** Reserve `arrow-up-right` (`↗`) strictly for links that open an external site or new tab; never use it for in-app navigation (such as Preferences). In-app links end in a Lucide `chevron-right`.
- **No text glyphs as icons:** menu, reorder, remove and arrow controls use Lucide (`menu`, `arrow-up`, `arrow-down`, `x`, `chevron-right`) with `aria-hidden` and a named control, never `☰ ↑ ↓ × → ↗` characters. Lucide is the only icon renderer; the Tabler subset was removed.
- **Discord channel conventions:** Use `#` for text channels and a speaker icon (`volume-2`) for voice channels—never `#` for voice channels.

---

## 7. Navigation & Information Architecture

### Sidebar Structure
- **MONITOR:** Overview, Activity, Analytics
- **DISCORD:** Commands, Automations, Announcer, Expressions
- **SERVICES:** Game Tracker, Patchy, Sweep, Lookup, Integrations
- **MEDIA:** Recordings, Rewind
- **SYSTEM:** SwiftMesh *(shown permanently when multi-node or Ruru is configured; discoverable via Settings when Standalone)*, Bot Profile, Settings
- **FOOTER:** Preferences

### Bot Profile

**System → Bot Profile** (`#botprofile`) follows Integrations’ grouped settings layout. **Personality** sets the tone for conversational AI replies and AI help introductions across servers and DMs. Standard keeps existing prompts. The optional **Dynamic statuses** switch enables Apple Foundation Models on the active bot’s Mac. Preview uses the draft tone and selected situation without saving, posting to Discord or consuming the live rotation. It shows sample counts. Only admins can read the personality or request generation.

SwiftBot chooses the situation with the existing triggers. A fresh on-device session gets the tone, situation and local part of the day. SwiftBot adds counts after generation and keeps recent lines in memory. Saved lines rotate immediately on startup, while waiting or if the model cannot supply a usable batch. The personality editor saves only `botProfile` and the status editor saves only `discordStatus`.

The first line for each situation previews sample counts. The **Playful Lines** library appends one idea to the selected situation in the shared Discord status editor. Keep the Settings shortcut, per-situation drafts and the existing rotation and trigger controls in `js/views/settings.js`. Reuse the bootstrap configuration. Only Save writes the draft, and Retry repeats the configuration read.

### Integrations

Use Settings as the layout peer for **Services → Integrations**. The route owns the admin read and Highlighter editor in `js/views/settings.js`. For active Highlighter features, refresh SwiftBot’s cached status every 15 seconds while the page is visible. Pause for open dialogs and pending reads, and stop on departure. Administrators can edit both Highlighter addresses, check the draft reel server and submit a write-only pairing key. Store the key in Keychain on the bot’s Mac. Only reuse it for the paired reply address, server and channel. Keep the status visible beside each shared `.icon-btn` gear. Highlighter opens the settings dialog. SwiftMiner, Emoji.gg and MyInstants use native disclosures for read-only pairing or connection details and directions to the Mac settings. Show the Emoji.gg and MyInstants descriptions only inside their gear disclosures. Keep open disclosures and keyboard focus through status refreshes. A provider that has been enabled without a connection check shows Enabled. Highlighter shows Connected once it answers a reel check, reply sync or the daily check used when only quote export is on. A current issue takes priority over an earlier success. SwiftMiner uses the same paired and enabled state as the Mac. The Settings link opens this route through `selectView`. Use the bundled logos for all four integrations. Keep connected companion rows free of feature descriptions. Show a short timestamp only when Highlighter has synced replies or SwiftMiner has made authenticated contact this session. Refresh reads these values without contacting either app. Keep the previous success time visible alongside a sync failure and recovery guidance.

### Sidebar & Mobile Behaviour
- Navigation rows and the Preferences link use the [selected density](#density). Shorter windows reduce spacing around groups while keeping row heights consistent.
- The navigation list scrolls independently of the main content and pinned footer.
- **Preferences → Navigation → Auto-hide sidebar** is off by default and saved per account in this browser. Reset to defaults restores pinned navigation. Above 880px, enabling it gives the page the full width. Resting the pointer at the left edge for 150ms reveals the sidebar over the page without taking focus. It closes 240ms after the pointer leaves or immediately on navigation. The Show sidebar button in the page header opens the same focus-contained drawer as the mobile menu. Both paths respect Reduce Motion.
- On mobile (`≤ 880px`), every available destination is accessible in the slide-over drawer. The closed drawer is `inert` (no tab stops); the open drawer contains focus, makes the page `inert`, closes on Escape and returns focus to the menu button, or to the new page's `h1` after navigating.
- Existing URL hashes (`#welcome`, `#moderation`, `#events`, `#automations`, etc.) remain functional and route directly to the corresponding Automations hub tab. `navigableViews()` registers the three specialist routes, so reload, palette, Back and Forward all agree on the active tab, title and sidebar parent. All and Rules share `#automations`.
- The `⌘K` palette is a modal dialog: Tab stays inside it, Escape closes it and returns focus to the opener, and choosing a destination focuses that page's `h1`. The palette and Recordings share the first page via `ensureMediaLibrary`. Render the static hint immediately. A late count must preserve the query, selected destination and focus. Keep media access off the Overview startup path.

### Standard Page Anatomy (6 Regions)
Every WebUI destination follows a shared 6-region vertical composition defined in `css/design-system.css` (`--page-header-height: 44px`, `--page-region-gap: 16px`, and `--page-section-gap` from the selected density). Omit regions a page does not need.

1. **Page Header (`.section-sticky` → `.section-sticky-row`):** Despite the historical class name the header scrolls with the page (computed `position: static`); do not make it sticky without separate focus and viewport testing. Identical `44px` minimum height, `16px` bottom margin, `36×36px` feature icon tile (`10px` radius), `h1.section-mini-title` at `21px / 650` (`19px` at `≤ 880px`, `10px` icon-to-title gap), optional `.scope-pill`, and right-aligned **page-level actions only** (`.section-actions`: primary CTA, global refresh/export/clear, or server scope picker). Never place content search fields inside the Page Header.
2. **Page Toolbar (`.page-toolbar`, optional):** View-level mode switcher directly beneath the header (Expressions `Emojis | Soundboard`, Analytics period, Recordings `Recent | Games`). One mode switch per level. Filters never share this row.
3. **Page Summary (`.ub-status` / `.page-summary`, optional):** Compact KPI strip with uniform `16px` bottom margin. Pages whose first region after the header is Page Summary align at the exact same vertical offset across destinations.
4. **Page Navigation & Content Filters (`.page-filters` / `.page-filters-stack`, optional):** Search field (`.search-field`), sort/filter dropdowns, sub-tabs (`.tab-strip`), and `.filter-chip` rows directly above Main Content.
5. **Main Content (`.gt-shell` / `.settings-shell` / `.wiki-shell`):** Uniform section headings (`.ub-group-head h2` and `.ub-group-label`: `13px / 600`, `color: var(--muted)`, `Title · Count` grammar) above `.ub-group-card` / `.ub-list` surfaces.
6. **Contextual Drawers, Dialogs & Footer Actions (optional):** Opaque `--dlg-bg` modals (`#modalOverlay`, `#confirmOverlay`) and contextual sync/footer bars.

### Automations Hub
- Consolidates **All | Rules | Moderation | Welcome Flow | Events** inside a **single unified `#automationsView` page shell** with one stationary header and one compact, content-width segmented control (`display: inline-flex; width: fit-content; max-width: 100%`) supporting `ArrowLeft` / `ArrowRight` / `Home` / `End` keyboard navigation.
- **Stationary page identity (Apple macOS HIG toolbar pattern):** All five tabs share a 3-column grid header (`grid-template-columns: 1fr auto 1fr`, `44px` minimum height): orange **Automations** title on the left, the compact segmented control mathematically centered in the middle (`All | Rules | Moderation | Welcome Flow | Events`), and contextual actions on the right (`+ New Rule`, `Refresh`). On narrow viewports (`≤ 1080px`), the segmented control drops cleanly onto a left-aligned second row. Switching tabs produces `0.0px` shift on the header, segmented control, and 3-column `.ub-status` summary strip.
- **Unified visual grammar across all five tabs:** Modeled on the `All` tab—every tab opens with a 3-column `.ub-status` summary strip, uses `Title · Count` section headings, and renders uniform `36×36` icon tiles with `[Title] [Badge]` inline metadata (`Rule`, `Voice`, `Message`, `Moderation`, `Step 1`–`4`, `On leave`, `Scheduled`) and quiet single-line empty states.
- **Shared automation row grammar:** All tabs use consistent `36×36` semantic leading icon tiles (matching each automation's icon across `All` and its specialised tab, including blue calendar tiles on Server Events), uniform row padding and typography, crisp `:focus-visible` outlines, concise locale-aware timestamps (`14 Dec · 10:52 am` via `formatShortDateTime`), and readable disabled states (`>= 4.5:1` WCAG AA contrast—never blanket low opacity on titles or descriptions).
- **Search stays mounted:** All, Rules and Moderation update their results and counts in place. Never rebuild a panel that contains the focused search field (audit H2): replace the result list only, so caret, selection and focus survive typing.
- **Specialised workflows preserved:** Welcome Flow retains ordered join/leave steps with `Send test` (`.mini-btn.auto-inline-action`) anchored inline on the `Public greeting` row, wrapping onto its own line below `640px` instead of colliding with the step badge; Moderation retains enforcement overview, templates, and activity; Events retains Discord server events and announcements; Rules retains the `WHEN → IF → THEN` builder and Simulator.

---

## 8. Cards, Panels, Buttons & Forms

### Cards & Panels
- **No cards-in-cards:** Avoid nesting bordered glass cards inside other glass cards unless representing a distinct repeated row or interactive preview.
- **Balanced grids:** Use responsive `repeat(auto-fit, minmax(..., 1fr))` grids for KPI strips and summary tiles so odd item counts (5, 6, 3) distribute cleanly without lonely orphans.
- **Stable expansions:** Expanding diagnostic details (e.g. Overview *Show details* / *Hide details*) must not duplicate summary tiles or cause jarring layout shifts.

### Button Hierarchy
- **Primary (`.primary-action`):** One dominant action per header or modal footer (`38px` height, `10px` radius, accent gradient, e.g. `Save`, `New Rule`, `Add Target`).
- **Secondary (`.secondary-action`):** Supporting actions (`38px` height, `10px` radius, `--ub-fill` + `--ub-stroke`, e.g. `Check`, `Simulate`, `Refresh`, `Cancel`).
- **Tertiary (`.tertiary-action`):** Quiet text-only inline action (`38px` height, transparent fill, hover tint).
- **Compact (`.mini-btn`):** Row-level secondary action (`32px` height, `10px` radius, `12.5px` text, e.g. `Swap`, `Edit`, `Test`).
- **Icon-only (`.icon-btn`):** Square `32×32px` inside rows/cards; automatically `38×38px` with subtle fill/border inside `.section-actions` or with `.is-toolbar` so header icon actions align cleanly with adjacent `38px` buttons and selects.
- **Destructive (`.is-destructive`):** Solid red gradient on `.primary-action.is-destructive`; red-tinted fill/border (`--danger-ink`, `--danger-bg`, `--danger-border`) on `.secondary-action.is-destructive` / `.mini-btn.is-destructive`; red ink on `.tertiary-action.is-destructive` / `.icon-btn.is-destructive`. Always guarded by confirmation for irreversible deletes or log wipes.
- **Disabled state:** Visually muted (`opacity: var(--disabled-opacity)`, `cursor: not-allowed`) and non-interactive.

### Shared Control Primitives (`css/design-system.css`)
All controls are owned authoritatively by `Sources/SwiftBot/Resources/admin/css/design-system.css` using tokens on `:root` (`--control-height: 38px`, `--control-compact: 32px`, `--control-radius: 10px`, `--panel-radius: 16px`, `--inset-radius: 12px`, `--dialog-radius: 18px`, `--pill-radius: 999px`, `--ub-fill`, `--ub-stroke`, `--ub-divider`, `--ub-chevron`, `--status-*`, `--danger-*`, `--focus-color`). **Never add `#appShell input` / `#appShell select` overrides or reinvent these primitives in feature CSS:**
- **Inputs & Selects:** `.field-input`, `.field-select`, `.field-textarea`, native `<select>` (always `38px` height, `10px` radius, single `--ub-chevron` via `appearance: none`—never double or missing chevrons).
- **Search Fields:** `<label class="search-field"><i class="lucide" data-lucide="search"></i><input type="search" ...></label>` (`38px` single-bordered wrapper with borderless inner `<input>`).
- **Segmented Controls:** `.segmented` (`38px` height, `10px` radius, supports text-only and icon+text buttons with identical geometry).
- **Secondary Tab Strips:** `.tab-strip` + `.tab-strip-btn` (`32px` height, tinted active state).
- **Filter Chips:** `.filter-chip` + `.filter-chip-count` (`30px` capsule toggle pills with active accent state and `aria-pressed`). Chips are predicates only: commands such as Import or Suggest renames are buttons outside the chip group.
- **Badges & Status:** `.op-status-badge` (6 canonical operational states) and `.badge` (`.is-accent`, `.is-warn`, `.is-danger`).
- **Tooltips:** `[data-tooltip]` (default top placement; add `data-tooltip-pos="bottom"` on header/top-edge controls).
- **Empty States:** `.ub-empty` with optional `.ub-empty-icon`, `.ub-empty-title`, `.ub-empty-sub`, and `.ub-empty-actions`.
- **Tables & Grouped Rows:** `.data-table`, `.ub-group-card`, `.ub-item` / `.ub-item-main` (including WCAG-AA readable `.is-off` state, and `.is-failed`, which turns the title the readable failed colour; Activity uses it for failed commands, and the row keeps a text label such as Error). Row outcomes (`.ub-item-status-text`) stay visible as text on phones; a hover `title` cannot carry status on touch.
- **Row menus:** `.action-popover` + `.action-popover-item` (`.is-danger`) with `bindActionPopover(trigger)` from `js/components/dialogs.js`. Native `popover`, opaque `--dlg-bg` surface in both themes, viewport-clamped, flips above near the bottom, Escape returns focus to the trigger. Use a plain disclosure of buttons and links, not `role="menu"`.
- **Settings switch rows:** `switchRow(id, title, desc, on, extra)` from `js/utils.js`. The visible title names the native checkbox (`aria-labelledby`) and the description describes it. Never hand-write an unnamed `.switch`.
- **Inline outcomes:** `.inline-result.is-ok` / `.is-error` (icon + text, status tokens) for local checks such as Validate or the last failover test. Not operational health; use `.op-status-badge` for that.
- **Read failures:** `readNotice(host, name, { retry, stale })` from `js/utils.js` shows a local loading state, then a persistent error with a Retry that repeats only the failed GET, marking retained rows as possibly out of date. Never show "none" while a read is pending or failed. A view loader wraps its GET in `readWithNotice(hostID, name, read, { hasData, rerender })`, which does this, ignores superseded responses and re-renders on success.
- **Filtered empty vs nothing yet:** when a search or filter hides every row, say how many are hidden and offer *Clear search and filter* in place (`filteredEmptyHTML` in Rules and Moderation). Reserve "No … yet" for lists that are really empty.
- **Help text spacing:** `.ub-help` that opens its container or follows a heading sits flush by rule; do not add `style="margin-top:0"`.
- **Screen-reader-only text:** `.visually-hidden` for the action a visible label implies ("John 12m, actions").

### Choosing the right layout

Start with the six regions and the closest existing peer. Use Overview or Analytics for a dashboard, Patchy for grouped collections, Preferences for settings, and Expressions or Recordings for a full-width library. Keep asset previews, charts and builders in their own workspace. Preserve one position for shared filters and actions when switching modes. The [Astra review](WebUI-Audit/ASTRA.md) includes examples at each size.

For a collection with short details or a review step, follow Activity and Sweep. Use one `.ub-list.glass` per group. Give each row a real `button.ub-item-main` with `aria-expanded="false"`. Put switches, menus and manual actions beside that button. The sidebar indicates the destination. The inset row tint and chevron identify the selected item. Keyboard focus has a separate outline.

- Call `detailInspector.open({title, icon, opener, onClose, body, footer})` from the feature controller. Pass a function that resolves the current row button from its stable key. Escape every dynamic value in body and footer templates. The returned panel is the root for local handlers. Keep the selection, validation and drafts with the feature. Clear the selected ID on close and sensitive state at session end.
- The panel docks as a labelled region from 1200 CSS pixels. Below that it contains focus and makes the shell inert. At 640px and below it uses the available phone viewport with safe-area padding. Resize in place. Leave long content scrollable and keep the primary action in the footer. Do not add an inspector hash or a second polling loop.
- Resolve selection against the unfiltered snapshot after a read. Use `detailInspector.mark()` after replacing rows. If the item is filtered out, keep the details and explain why. On expiry or revoked access, close and explain. A denied collection read clears protected rows and drafts. A network failure leaves the previous result visible with a stale notice. Guard pending results against stale channels, replaced controls and session changes. Use `close(false)` for navigation. Escape dismisses the top layer first.
- Use `eventSummary` in `dialogs.js` for a title, context, labelled outcome and clock. Escape names, context and clock markup at the call site. The helper escapes the outcome label. Activity keeps command and audit IDs and derives a key from log content, time and duplicate occurrence because native log offsets can move. Use `renderRunHistory` for execution timelines and diagnostics. Never treat an audit entry as an execution report.

### Development Component Gallery
Preview all shared components, variants, and interactive states in Light, Dark, and System appearances at `http://127.0.0.1:4179/components` when running `node Tools/AdminPreview/server.js`. The gallery (`Tools/AdminPreview/components.html`) lives outside `Resources/admin` and is **never** exposed by `AdminWebServer.swift` in production.

The gallery loads the production `utils.js`, `status.js` and `dialogs.js` and uses the production ancestor chain (`#appShell` → `.section-sticky` → `.section-sticky-row`), so its specimens compute the same styles as live pages. Specimens built by a production helper (`switchRow`, `readNotice`, `bindActionPopover`, `confirmDialog`, `confirmDestructive`, `operationalStatusBadge`) must call that helper, not copy its markup. When you add or change a shared primitive, add or update its specimen in the same change; `regression/gallery.test.cjs` checks the gallery's geometry, keyboard paths and accessible names.

### Navigation and editor ownership

- Use `selectView` for page and Automations tab transitions. Rules uses `#automations` and All uses `#automations/all`. The shared scroller resets on a destination change. A filter update stays on its page. Back and Forward dismiss pending confirmations and cancel open drafts before moving focus to the destination title. A submitted request can still complete.
- Build exclusive options with a named group, selected state and `bindChoiceKeys`. Restore focus if the editor rebuilds the group. Update independent toggle buttons in place, as Activity does.
- Announcer and Patchy use `.ac-choice-row` and `.ac-tint-choice` for editor colours. Give the group an accessible name and each radio a label. Use `bindRadioChoices(group, changed)` to keep a single tab stop, handle arrow keys, Home and End, and update `aria-checked` in place. The returned selector synchronises a custom colour input without rebuilding the editor. Compare the Editor colour specimen on `/components`.
- Use `bindEditorDelete` for nested delete confirmations. Use `commitEditor(button, write, refresh)` for a modal save. Capture the button before awaiting anything. The write must reject on refusal. The refresh callback owns the accepted change and the read with Retry. Remove a deleted item from cached lists before requesting fresh data. Never retry the write on a read failure.
- Use `editorFeedback(message, field)` for submit validation and `editorValidity(save, hint, message)` for live validation. Keep the draft and use the existing hint or inline result. The gallery editor simulates a refused first Save and a successful retry.
- Keep read initiation separate from rendering. Commit Analytics period and data together. Rewind reads on entry, selection change, explicit Retry or a relevant write. Its progress timer belongs to `SwiftBotLifecycle`.

### Forms, Controls & Feedback
- **Selects:** Always apply `appearance: none; -webkit-appearance: none;` consistently with a single custom chevron—never double chevrons.
- **Booleans:** Use toggle switches for immediate on/off states and a single custom-styled checkbox for multi-select form options.
- **Save feedback:** Auto-saving toggles (e.g., Settings) must show a quiet, brief `"Saved"` confirmation toast/indicator. Multi-field forms and modals use explicit `Cancel` and `Save`.
- **Confirmation by consequence:** `confirmDestructive(title, bodyHTML, label, onConfirm)` for a standalone irreversible operation: it focuses Cancel first, disables the commit only while in flight, and keeps the dialog open with the server's error on failure. `confirmDialog({ destructive: true, ... })` for a second layer that must keep an editor draft open. Name the object, scope, count and consequence ("Live copies stay on Discord", "assets stay") and use the real verb. No two-click "armed" buttons.
- **Selection safety:** A bulk action acts only on the selection the confirmation names. Show selected versus hidden counts, offer a visible-only choice, clear selection on any server, library, kind or collection change, preserve it on failure and clear it on success.
- **Large pickers:** Pickers backed by hundreds of Discord channels or roles must support search, indicate when results are capped, and distinguish already-selected items from no-match queries.
- **Required fields & validation:** Mark required fields clearly and validate trigger/action compatibility before reporting success.

---

## 9. Data Visualisation, Accessibility & Standby

### Data Visualisation
- Format large numbers with locale separators (`3,443h`, `12,480`) and compact large durations so KPI values never truncate.
- Provide hover/focus tooltips on all bar and hourly charts so exact counts are always inspectable.
- Step x-axis labels adaptively on narrow viewports so dates never collide or overflow card bounds.
- Preserve scroll position when switching time periods (`7d` / `30d` / `12m`).

### Accessibility
- Expose **at most one visible `<main>` landmark** at a time.
- Every open modal must carry `role="dialog"` (or `role="alertdialog"`) and `aria-modal="true"`; hidden palettes must not expose active dialog semantics.
- Every toggle, icon button, and select must have an accessible name (`aria-label` or associated `<label>`). Repeated editor fields get step-specific names ("Send to, step 2").
- **Label in name:** a control with visible text is named by that text. Do not put an `aria-label` on a row button or text button that replaces or omits its visible title; add context with `.visually-hidden` text or `aria-describedby` instead. Visually hide (do not `display:none`) a label that is the only name on phones.
- Real tabs (`role="tab"`) need a named `tabpanel` and arrow/Home/End roving focus (`bindChoiceKeys`). Period, layout and series choices are `role="group"` with `aria-pressed`; exclusive preferences are `role="radiogroup"`.
- Text meets `4.5:1` (large `3:1`) in both appearances, including over glass. Never lower a whole row's opacity to show "off" or "disconnected"; say it in text.
- Interactive targets are at least `24×24px` (checkboxes, compact links, disclosure summaries). Inline links inside a sentence are the only exception.
- Use `prefersReducedMotion()` for scripted motion. It reads the system media query directly. When active, scroll instantly and let the reader advance Replay manually. Keep the retired per-account motion override out of Preferences.
- No horizontal scrolling of `.content` or `#memberHome` at `320px`. Grid tracks that hold text use `minmax(0, 1fr)`.

### Standby WebUI (`standby.html`)
- Remains intentionally calm and read-only with no admin sidebar or mutation controls.
- Uses **Standby** (or **Worker**) terminology consistently, aligns surface tokens with light/dark appearance and subtle Aurora tint, and—when Ruru or cluster status provides an authoritative, credential-free HTTP/HTTPS Primary WebUI origin—surfaces a safe link pointing operators to the active Primary's website.

---

## 10. Frontend Architecture & Packaging

The Admin WebUI uses vanilla HTML, CSS, and JavaScript (no external frontend framework or build pipeline) packaged as a folder reference (`Sources/SwiftBot/Resources/admin`) inside `SwiftBot.app/Contents/Resources/admin/`.

Escape dynamic option IDs and labels with `escapeHTML`. For recording thumbnails and playback, use `localMediaURL` and `mediaMP4URL`. They check the origin before appending the access token. Escape the complete URL in markup and assign URLs directly to DOM properties. Playback deadlines stay with the player so a member clip and an admin clip use the same cancellation path.

### Directory Structure
```text
Sources/SwiftBot/Resources/admin/
├── index.html                   # Shell, page markup, bootstrap, appearance, viewRoutes and shared helpers
├── standby.html                 # Restrained read-only Standby / Worker status page
├── css/                         # Loaded in this order; only these five stylesheets exist
│   ├── base.css                 # Shell, themes, Aurora wallpaper, sidebar, base layout, legacy feature rules
│   ├── design-system.css        # Single source of tokens and shared primitives (buttons, fields, search,
│   │                            #   segmented, tabs, chips, badges, status, rows, menus, inline results)
│   ├── components.css           # Feature layout (Overview, Analytics, Game Tracker, Recordings…) and dialogs
│   ├── refinements.css          # Automations hub shell and a few historical overrides (do not grow)
│   └── expressions.css          # Expressions gallery, chat preview, waveform and Swap dialog
├── js/
│   ├── state.js                 # Controlled application state store (SwiftBotStore) & stale-response sequence tokens
│   ├── api.js                   # Shared API layer (SwiftBotAPI getJSON/postJSON/request, requestErrorBody/Text): safe JSON parsing,
│   │                            #   human-readable errors (codes on err.code), no mutation retries
│   ├── lifecycle.js             # Feature view lifecycle manager (SwiftBotLifecycle): activate/deactivate & timer cleanup
│   ├── utils.js                 # escapeHTML(), formatting, media URLs, saveSwitch(), setMessage(), showSaveStatus(), readNotice(), readWithNotice(), switchRow(), bindChoiceKeys(), bindRadioChoices()
│   ├── status.js                # Six-state operational status taxonomy & Overview health labels
│   ├── components/
│   │   ├── activity-history.js  # On-demand run list, filters, inspector and diagnostic copy
│   │   ├── dialogs.js           # Dialogs, editor rows, sections, toggles, writes and feedback, focus and row menus
│   │   ├── feature-icons.js     # SF Symbol mapping, Lucide glyphs and gradients shared by sidebar, headers and palette
│   │   ├── palette.js           # Command Palette (⌘K / Ctrl+K): contained focus, Escape, focus return
│   │   └── discord-picker.js    # Type-ahead for every <select data-channel-picker|data-role-picker>: chips, Show more
│   └── views/
│       ├── overview.js          # Live status, voice actions, activity, weekly highlights and timers
│       ├── auth.js              # Sign-in methods, passkeys, session transitions and sign-in artwork
│       ├── member.js            # Member launcher, Replay and shared member read handling
│       ├── automations-hub.js   # Hub tabs, rules, rule editor, simulation and moderation
│       ├── commands.js          # Command catalogue, search and music link settings
│       ├── settings.js          # Settings, sign-in access and personality editors
│       ├── analytics.js         # Committed period, request channel and charts
│       ├── rewind.js            # Archive, Replay, story and recap progress
│       ├── activity.js          # Unified Activity feed, filters, search, export, and lifecycle-managed refresh
│       ├── expressions.js       # Emojis & Soundboard: server, Vault, Collections, bulk actions, Swap
│       ├── swiftmesh.js         # SwiftMesh cluster map, nodes, Ruru ownership, handover test, lifecycle polling
│       ├── preferences.js       # User Preferences (theme, wallpaper, accent, density, start page, passkeys)
│       ├── announcer.js         # Voice channel configurations and live state
│       ├── patchy.js            # Monitoring targets, sources and editor
│       ├── welcome.js           # Welcome Flow steps, previews and invite roles
│       ├── wikibridge.js        # Lookup sources, starters and editor
│       ├── recordings.js        # Admin library, member clips, shared player, comments and media access
│       ├── gametracker.js       # Provider connections, tracked players, post style and rank history
│       └── sweep.js             # Sweep rules, suggestions, rule editor and run reports
└── assets/                      # Static icons, Lucide, HLS.js, node-role.js
```

### Moving code out of `index.html`
Load classic feature scripts before the inline shell. Use shared helpers such as `escapeHTML` from `js/utils.js` in both production and the gallery. Call shell helpers such as `showModal` and `postJSON` only from functions after startup. Move the existing controller and its state together, update source assertions and add each script to the `AdminWebCopyTests` bundle list. Avoid leaving an inline copy.

The shell’s `viewRoutes` maps each destination to its title and either `render` for a straightforward render or `enter` for custom entry work. Use `nav` for a shared sidebar parent and `page` for a different section ID stem. `automations/all` shares the Automations section. Keep route selection, history, scroll and focus in the shell. `shell.test.cjs` checks that the registered routes match the rendered navigation and sections. The Node suite checks controller ownership and rejects unmanaged intervals in feature views.

Keep feature data, its read and editor together. Use `saveSwitch` for immediate switches and `commitEditor(button, write, refresh)` for editor submissions. Omit `refresh` when the action needs no follow-up read. Check the returned boolean before showing a follow-up dialog to avoid replacing a newer editor. A `readWithNotice` success calls its render callback once. Preserve draft state across retries, capture the initiating button before awaiting a write and check that it still belongs to the visible editor before updating it. Use `SwiftBotLifecycle.setViewTimeout` for delayed refreshes. Completed timeouts release their entries and leaving the view cancels pending timers.

Recordings retains the selected clip separately from its player. Background library updates keep a mounted player intact. Deactivation flushes progress, releases playback and probes, cancels suggestion reads and clears the element’s clip ID. Returning to the view attaches a fresh player to the selected clip. Game Tracker post style and player saves use `commitEditor`. A refused save retains the draft, and an accepted write followed by a failed refresh can retry the read separately.

### Execution history

**Inspect automation and Sweep outcomes without losing the current run.** The layout peer is the **Activity grouped list**. Rules, Moderation, Events and Sweep share the standard list and row button. The execution disclosure adds a 44px minimum touch target and turns the trailing chevron when the timeline opens. Status text, an icon and a separate clock remain in the row. Long reasons wrap on expansion. The [phone comparison](../Documentation/WebUI-Audit/evidence/history/inspector-390.webp) illustrates the difference.

- Use `renderRunHistory(host, options)` from `js/utils.js` with a unique host ID. The component loads on demand. Each view supplies a stable key, timestamp, time label, title, outcome, execution status, optional subtitle, facts, duration, steps, guidance, diagnostic fields and contextual actions. Keep the fields as text. Exclude credentials, message samples, AI output and member identities from diagnostics. A history action may open the current rule or a historical report. Never replay an effect from history.
- The latest five appear by default. **View all** opens search and a status filter within the available snapshot. Search includes rule names, servers, channels, triggers and outcomes where recorded. While inspecting a run or using the controls, **Show updates** applies the latest snapshot on request. No additional API polling is needed. Calendar dates follow the browser’s time zone.
- Each Automations tab receives up to 100 journal entries by last update, scoped by the saved rule category before limiting. The journal retains at most 1,000 checkpoints across categories and prunes completed runs older than seven days on save. A historical name can differ from the current editor. Deleted rules remain inspectable. A cooldown is mirrored to the analytics log with an independent ID. Use the journal for cooldowns whenever available and fall back to legacy log records without matching names or nearby timestamps.
- Live conditions describe the aggregate result of the recorded logic. A nonmatching trigger or top-level filter normally creates no run. Inactive branches are distinct from failed steps. Older checkpoints may have no timing, destination or action outcome. Keep those omissions visible through conservative wording. **Needs review** means an action may already have taken effect.
- Sweep retains up to 50 reports locally. Keep candidates, confirmed deletions, protected messages, deferred work and unconfirmed outcomes separate. **View report** opens the original report. Simulations never count as deletions.
- The main Activity feed shares calendar labels and keeps its category filters, audit levels, copy, pagination and clear workflow. Moderation’s separate enforcement audit has no journal linkage. Overview is a live summary. Game Tracker records rank events, Expressions shows usage and asset versions, Commands uses the Activity feed, and Announcer and Patchy show current service state. None of those data sources provides a rule execution timeline.

Run `CAPTURES=/tmp/history node --test history-visual.cjs` in the regression folder on both revisions with the same synthetic data. Compare with `compare.cjs`. See the [desktop](WebUI-Audit/evidence/history/rules-1440.webp), [iPad portrait](WebUI-Audit/evidence/history/rules-834.webp), [iPad landscape](WebUI-Audit/evidence/history/inspector-1194.webp) and [Sweep](WebUI-Audit/evidence/history/sweep-history-390.webp) comparisons.

### Sweep

[Channel housekeeping](SWEEP.md) follows Patchy’s grouped collections and Game Tracker’s segmented navigation. Channels reuses the bootstrap snapshot on initial entry. It opens with health, rules, suggestions and recent history. Manual Run and the enable switch are independent of editing. Pausing uses `saveSwitch`. Resuming a live rule goes through simulation and confirmation. Analysis owns observations, failures, targeted rescans and optional daily reads. History separates confirmed results from plans.

Show how many schedules can run live, when only simulations are scheduled, and when nothing runs automatically. A saved manual clear can open **Set up daily bot cleanup** for its channel. This starts the **Daily bot cleanup** template as a separate simulation with its own ID. Never copy the clear’s source, announcements or approval.

Select a suggestion to review the source, age, scan projection, schedule and protections. Keep observed examples, scanned messages, candidates, protected counts and actual deletions distinct. Show an unavailable preview explicitly. Pins and reactions remain protected. **Continue to editor** carries edits into the full builder. **Simulate** uses its existing validation and report. The inspector caches unsaved input in memory for the same suggestion and scan in this session. A changed or expired scan invalidates the draft with a notice. Keep destructive confirmation scoped to the actual target and count. See the [wide review](WebUI-Audit/evidence/astra/review-1580.webp) and [phone review](WebUI-Audit/evidence/astra/review-390.webp).

### Overview, authentication and the member portal

- Overview puts critical issues before warnings, then shows voice members, the latest five matching events, weekly activity and Bot status. Keep informational notes inside Show details. The healthy view starts with voice and activity directly below the greeting and summary. See the [phone](WebUI-Audit/remediation/overview-2026-12-15/overview-390.webp) and [desktop](WebUI-Audit/remediation/overview-2026-12-15/overview-1440.webp) comparisons.
- The summary counts commands this session and recordings in the last 24 hours. Weekly sparklines and Daily totals share the seven-day Analytics response. Sum the local recording buckets for the week because the game ranking only includes five games. Keep Daily totals open across a refresh and keep the voice and command links to Analytics and the recording link to Recordings.
- `enterOverview` shares the first dashboard read with bootstrap. `reconcileOverviewHealth` folds in delayed Patchy and Sweep alerts. The clock preserves that severity. Retain the one live attention list and the expanded state of diagnostics. Weekly Retry repeats only the analytics GET. The activity buttons use `bindChoiceKeys` and keep a single tab stop.
- `showSurface` controls visibility for sign-in, admin and member pages. Only the admin shell uses `viewRoutes`. Sign-out waits for server acknowledgement. A failed request keeps the current surface available for retry. Session expiry dismisses dialogs, clears member and media state, and stops view timers. A sensitive action asking for reauthentication does not by itself end the session.
- Sign-in keeps the 2.2.3 SwiftBird card and Aurora wallpaper. Show only confirmed methods after the options read succeeds. Retry repeats that read alone. Use a neutral greeting after explicit sign-out. Reserve the local form for the admin account set up in SwiftBot. If other methods are available, Back and Escape clear the password and feedback, keep the username and restore focus to **Local admin sign-in**. Otherwise show the form immediately.
- Show **Checking your session…** on slow startup and after sign-in. If a submission loses its response, verify the session with `GET /api/me`. **Check session again** repeats only that read. Keep the 10-second network deadline separate from the device passkey prompt. After an options retry, focus the first available method or the unavailable notice. For a password lockout, use the server’s `retryAfterSeconds` and keep Back available. Never guess a retry time or resubmit automatically.
- Keep the sign-in choices and Retry at least 44px high. In short landscape windows, place the SwiftBird, bot name and status in one row above the password fields. Keep taller errors and long names scrollable.
- Use `confirmDialog` with the passkey name and Cancel focused before removal. A refused removal leaves Preferences open. Use the bundled Lucide library for sign-in artwork and remove the artwork when sign-in is hidden.
- Member launcher labels update in place. Reuse the initial Replay request and the production personal Replay renderer. Use `readMemberPage` for both member pages. Its request token covers the shared content region, including Back, session changes and later selections. Keep the last successful selection until a new read succeeds. Retry must request the failed selection or page. Keep Clips rendering, playback and media access in `recordings.js`.

### Resource Serving & Security
- `AdminWebCopyTests.expectedJS` is the common list for the shell’s linked scripts, native bundle checks and HTTP serving tests. The on-demand Activity inspector has separate checks so it stays out of startup.
- `AdminWebServer.swift` serves `/css/<name>.css`, `/js/<name>.js`, `/js/components/<name>.js`, and `/js/views/<name>.js` via strict filename allowlist regexes (`^[a-z0-9-]+\\.(css|js)$`), rejecting path traversal (`..`, `/`), with explicit UTF-8 MIME types and `Cache-Control: no-cache` so app updates never serve stale assets.
- Content Security Policy (`script-src 'self' 'nonce-...'`, `style-src 'self' 'unsafe-inline'`) remains strict without weakening.
- `Tools/AdminPreview/server.js` serves the exact same files directly from disk for rapid UI iteration.

### Worked Example: Adding or Modifying a Feature View
1. **Locate the module:** Edit an existing view in `Resources/admin/js/views/<feature>.js` (or create a new `js/views/<feature>.js` and register `<script src="/js/views/<feature>.js"></script>` in `index.html`).
2. **State & API:** Keep feature-specific state private inside the module. Read with `SwiftBotAPI.getJSON(url, { channel: '<feature>', fallbackError: '<Feature> unavailable' })`; the channel discards stale out-of-order responses (a stale result rejects with `err.stale`, which callers ignore). Write with the page's `postJSON(path, body)`, which delegates to `SwiftBotAPI.postJSON` with the session's CSRF token and never retries. A failed request's `message` is the server's human message or empty, so write `error.message || 'Could not save X.'`; read machine codes with `requestErrorBody(error)?.error` and prefer `requestErrorText(error, fallback)` for display. Show save confirmation via `showSaveStatus('saved', 'Saved')` only after backend confirmation.
   - Use `SwiftBotAPI.request(url, init)` for a raw response such as an HLS playlist, download or response with status-specific handling. Only `js/api.js` calls `fetch`. Leave the browser transport untouched. `auth.js` installs a fresh `setUnauthorizedHandler` callback per authenticated session and clears it on exit. A same-origin `/api/` 401 carrying `unauthorized` expires only the session that sent it. Login refusals and `reauth_required` stay local.
   - For a bounded JSON read, use `getJSON` with `timeoutMs` and an optional caller signal. The API clears the timer after success, failure or cancellation. Raw stream requests keep their own signal for the full lifetime of the body.
   - Keep the last successful rows on screen when a filter fails. Use `readWithNotice` to retry the failed GET. Only commit filters with their data. Keep destructive actions and other writes out of retry callbacks. `setMessage` and `showSaveStatus` share the bottom notification area. The latest replaces its predecessor.
3. **Lifecycle.** Register view hooks with `SwiftBotLifecycle.registerView`. Activation runs once on entry. Selecting the same view again runs its route handler without reactivating it. Register polling and delayed work with `setViewInterval` and `setViewTimeout` on the lifecycle manager. Use `cancelViewTimer(view, handle)` to stop one timer early. Leaving or signing out clears the view’s timers. Settings suspends bot status checks on departure and resumes the remaining reads on return. Member Replay closes its overlay and cancels timed advance on Back or session expiry. Only the sidebar’s attention dots need to refresh across admin routes. `showSurface` installs one `setAdminInterval` on admin entry and clears it on every surface change. Attach editor listeners to the rendered content so reopening an editor cannot accumulate handlers on `#modalBody`.
4. **UI & Status:** Reuse `operationalStatusBadge(...)`, `showModal(...)`, `confirmDestructive(...)`, `switchRow(...)`, `readNotice(...)`, `bindActionPopover(...)` and `.scope-pill`. Put feature layout in the feature's existing stylesheet (`components.css` or `expressions.css`), shared values and primitives only in `design-system.css`. Never add inline `<style>` blocks, a new stylesheet, or `!important` (see §11).
   - Build standard editor rows, sections and switches with `editorRow(label, html, forID)`, `editorSection(icon, title, body)` and `editorToggle(id, checked, title, description, options)` from `js/components/dialogs.js`. Pass trusted markup and escape dynamic text. Use the toggle’s `disabled` and `indented` flags where applicable. The `layoutClass` option preserves the existing Announcer and Sweep spacing (`ac-enabled-row` and `sweep-enabled-toggle`). Additional variants require the §11 review. Use stable field IDs and bind events to the current draft. Compare Lookup and Announcer with `/components`. `components.css` owns editor layout, including the change from horizontal rows at 641px to stacked rows at 640px. `design-system.css` owns shared control styling.
5. **Verify:** Run `node --test Tools/AdminPreview/webui_unit_tests.mjs` (includes the drift guard), the browser suite in `Tools/AdminPreview/regression` (`npm test`), `xcodebuild test -only-testing:SwiftBotTests/AdminWebCopyTests` (asserts `Bundle.main` resource packaging), and inspect desktop + mobile + Standby via `node Tools/AdminPreview/server.js`. For shared changes, capture before and after screenshots (§11).

---

## 11. Enforcement & Change Workflow

**Maintenance mode.** The current design and behaviour are the baseline. Scope changes to a reported or reproduced defect, a measured regression, an accessibility gap or a requested feature. Keep cleanup local to that work. For a defect, capture the failing interaction and add a regression test. For performance work, compare the same workload before and after. Use the [latest verification report](WebUI-Audit/LIFECYCLE-2026-12-15.md) for the baseline and known limits.

The [WebUI audit](WebUI-Audit/README.md) and its [remediation checklist](WebUI-Audit/REMEDIATION.md) are the history behind these rules. Each decision has exactly one reference:

| Decision | Single reference |
|---|---|
| Intent, contracts and examples | This document |
| Shared values and primitives | `css/design-system.css` |
| Specimens | `Tools/AdminPreview/components.html` (`/components`) |
| Feature layout | The feature's existing stylesheet and `js/views/` module |
| Shell, wallpaper and themes | `css/base.css` |

### Before editing
1. Name a **peer page** with the same layout archetype (dashboard, collection, configuration, detail, workflow) and match its regions and controls.
2. Reuse the existing class or helper. If a control looks or behaves differently from its peer, fix the shared primitive or the page, not both separately.
3. A genuinely new visual variant needs a written justification: the user task that requires it, the peer it departs from, and a screenshot. Record it in `Tools/AdminPreview/regression/exceptions.json` (see below) and in this document.

### Status and interaction rules

- Keep the five admin sheets free of `!important`. The shared `.hidden` utility in `base.css` covers the app, member and dialog scopes. Limit higher-specificity display rules to `:not(.hidden)` where needed. Check the static sign-in state as well as deep links and Automations sub-tabs.
- The `prefers-reduced-motion: reduce` media query in `design-system.css` disables CSS animations, transitions and smooth scrolling, including pseudo-elements. Keep dynamic timing values in CSS custom properties. The compact dialog checkbox uses 38 × 22 px geometry. Only its transition selectors use `:where()` to keep their specificity low.

Use adaptive `--status-healthy`, `--status-degraded`, `--status-failed` and `--status-info` for legible text and glyphs. A tinted failure badge uses `--status-failed-on-tint`. Keep decorative `--status-*-fill` values stable across themes for tracks, bars and tints. The Overview dots retain their existing `--status-*-dot` hues. The shared sheet owns the switch track, knob, compact dialog checkbox, flexible field sizing, scope pill, save status, connection banner and modal hints. Keep row layout and the mobile breakpoint in `components.css`. Use `.op-status-badge` for Ready/Off and `.badge.is-danger` for Duplicate.

Keep tab-specific content and its read notice inside the same tab panel. Pass the inner results host to `readNotice`, which inserts a sibling. Entering Rules from any tab calls `refreshRuleList` to show cached results and refresh. A shared action popover tracks viewport changes while open and restores focus on Escape. Cover cross-tab transitions and resizing **during** interaction.

### Automated guards
- **Contract tests** (`node --test Tools/AdminPreview/webui_unit_tests.mjs`): one definition of `.action-popover`, one `switchRow`, confirmed bulk deletion, registered hub routes, no armed second clicks, no literal outcome colours, and the existing token and anatomy checks.
- **Drift guard** (`npm run drift` in `Tools/AdminPreview/regression`, also run by the contract tests once `npm ci` has been run there): parses every changed stylesheet and markup file and compares it with `main`. It rejects new rules outside `design-system.css` that restyle a shared primitive or any `*-btn`, `*-pill`, `*-chip`, `*-segmented`, `*-switch`, `*-badge`, `*-tab`, `*-input`, `*-select`, `*-choice` or `*-swatch` variant; ID-scoped field overrides; literal semantic colours; redefined control tokens; new `!important`; new layout `style=` attributes; and any new stylesheet. It tracks switch parts, modal controls, width and logical size overrides and the full enclosing CSS scope. A new control class in the shared sheet is checked against the classes already shipped across all five sheets. Existing debt is the baseline, so moving an unchanged rule costs nothing, and neither does dropping members from a top-level selector list (the remaining selectors match the same elements with the same specificity). Narrowing inside `:is()`, changing the value or moving the rule into a media query still counts as new.
- **Exceptions** live in `regression/exceptions.json` as `{ "match": "<exact drift line>", "task": "<user request>", "peer": "<peer page or control>", "reason": "<specific justification of at least 30 characters>", "evidence": "Documentation/<screenshot>.webp" }`. Record the task, peer and screenshot path verbatim in this guide. Use a real PNG, JPEG or WebP. Review the exception alongside the visual diff.
- **Browser regression suite** (`npm test` in `Tools/AdminPreview/regression`): Playwright with Chrome and WebKit against a private fixture server on a random loopback port, fixed clock and time zone, reduced motion, and every non-GET request intercepted and answered locally. Nothing reaches a real SwiftBot. It covers C1/H9 selection safety, menu bounds and contrast (including accent text for every accent), row collisions, deep links and history, drawer, palette and Replay focus, tab node stability, mid-query typing, accessible names and label-in-name, read failures and Retry, filtered-empty states, simulation, lifecycle cleanup, 320px reflow, one search width, 24px targets, section rhythm, reduced motion, one glyph per destination, member layouts, the gallery and Standby.
- `surfaces.test.cjs` verifies Overview refresh, focus and weekly retry, sign-in options, refused logout, passkey confirmation, member selection, pagination and session cleanup in Chromium and WebKit. Node tests enforce controller ownership. `AdminWebCopyTests` checks the scripts in the native bundle.
- **Maintenance checks** in `maintenance.test.cjs` cover startup requests, delayed service alerts, sign-in artwork, radio focus, retrying Announcer and Welcome actions and timer cleanup. The Node suite checks view script references and duplicate function declarations in the shell. It also rejects transport bypasses and duplicated editor templates. `reliability.test.cjs` checks concurrent and stale 401s, Commands saves, editor breakpoints, draft changes and Game Tracker refusals.
- **Performance checks** run in `npm test` or alone via `node --test performance.cjs`. Allow at most 12 API reads and 30 scripts during cold Overview startup, no duplicate API reads and no Overview timers after leaving. After one warm navigation cycle, four more Commands → Overview → Commands cycles must show no positive median growth in DOM nodes or JS listeners across five Chromium samples. Elapsed times and heap sizes are diagnostic. Document the user need and comparable before/after measurements for any proposed change to a limit. Use `SESSION_CYCLES=32 node --test session.test.cjs` to repeat navigation, dialog, playback and sign-in checks with garbage collection. Use locator waits to avoid retaining discarded DOM elements in the runner. See the [session measurements](WebUI-Audit/LIFECYCLE-2026-12-15.md#measurements).
- `streaming.test.cjs` uses a synthetic local H.264 fragment with bundled Hls.js in both engines. Verify busy and rejected seeks, fallback and delayed duration probes. `RecordingReliabilityTests` exports a temporary clip using AVFoundation.
- `visual.cjs` captures 39 states at two widths in both appearances, including Commands search, music watcher, the Sweep follow-up, session expiry, stale clips and Game Tracker rollback. Use the same script and fixture for each revision.
- **View regressions** in `recordings.test.cjs`, `gametracker.test.cjs` and `visibility.test.cjs` exercise real media playback with local silent audio, abandoned searches, refused saves and removals, hidden content, system motion changes and accounts with obsolete motion values in both engines. The Node contract rejects priority overrides across all five sheets.
- **CI** (`.github/workflows/webui.yml`): on pull requests and pushes to `main` that touch `Resources/admin/` or `Tools/AdminPreview/`, a macOS runner runs the drift guard against the merge base (or the pushed range), the contract tests and the browser suite. Pull requests also run the same capture harness against the base SHA and proposed version on macOS 15. Open the `webui-visual-review` artifact, check the change list and compare the affected routes, gallery and peers before approval. Missing pairs fail the job. The job never updates approved screenshots automatically.

### Documented row exception

**Show failed command titles in red in Activity** — The peer is the **Standard Activity error row**. Both retain the Error label. A failed command adds `.is-failed` to the shared `.ub-item` so the title uses `--status-failed`. Other errors keep their standard title. See the [desktop comparison](../Documentation/WebUI-Audit/remediation/follow-up/activity-1440.webp) and [phone comparison](WebUI-Audit/remediation/follow-up/activity-390.webp).

### Visual review for shared changes
```sh
cd Tools/AdminPreview/regression
npm ci
CAPTURES=/tmp/swiftbot-before node --test visual.cjs   # on main (or a worktree of it)
CAPTURES=/tmp/swiftbot-after  node --test visual.cjs   # on your branch
node compare.cjs /tmp/swiftbot-before /tmp/swiftbot-after /tmp/swiftbot-compare
```
`visual.cjs` captures the touched families (Commands, Expressions and its menu and Vault, the Automations tabs, Activity, Patchy, SwiftMesh, Recordings, the gallery) at 1440 and 390 in Light and Dark. `compare.cjs` writes one side-by-side image per page and width. Captures go to temporary folders, never to `Website/` (`screenshots.mjs` owns the published showcase images). A human reviews changed images; today's broken states are never accepted as reference images. Probe both sides of 820, 880 and 1080px when responsive rules change.


For the complete [Astra comparison](WebUI-Audit/ASTRA.md), also run `CAPTURES=<same-directory> node --test astra-visual.cjs` on each revision before comparing. Copy the capture script into the untouched checkout if necessary. The script uses the same preview, fixture clock and intercepted writes as the standard captures. Run `STRICT_VISUAL=1 node compare.cjs <before-dir> <after-dir> <output-dir>` to check that every size has both appearances. Inspect the changed pairs. For a new interaction, compare its nearest prior workflow and label the difference.
