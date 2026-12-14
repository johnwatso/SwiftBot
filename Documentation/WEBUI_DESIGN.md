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
| **Page Title** | `20–22px` / `650` | `1.25` | Sticky section header (`section-mini-title`) |
| **Section Heading** | `14–15px` / `600` | `1.35` | Group headings (`ub-group-head h2`) |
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
- `16px` (`lg`) — card internal padding, grid gutters
- `20–24px` (`xl`) — vertical rhythm between major page sections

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
- Dialogs / modals: `20–22px`
- Dividers: `1px solid var(--glass-stroke)` (hairline, never heavy opaque borders)

---

## 4. Colour Tokens & Appearances

Support **System**, **Light**, and **Dark** appearances seamlessly alongside the **Aurora** backdrop.

| Semantic Token | Light Mode | Dark Mode | Meaning |
|---|---|---|---|
| **Primary Text** | `#1d1d1f` | `rgba(255,255,255,0.94)` | Primary labels, values, headings |
| **Secondary / Muted** | `rgba(0,0,0,0.58)` | `rgba(255,255,255,0.64)` | Descriptions, metadata, timestamps |
| **Accent** | `#007aff` (or user accent) | `#0a84ff` (or user accent) | Primary actions, active nav, focus rings |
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
- **No misleading affordances:** Reserve `arrow-up-right` (`↗`) strictly for links that open an external site or new tab; never use it for in-app navigation (such as Preferences).
- **Discord channel conventions:** Use `#` for text channels and a speaker icon (`volume-2`) for voice channels—never `#` for voice channels.

---

## 7. Navigation & Information Architecture

### Sidebar Structure
- **MONITOR:** Overview, Activity, Analytics
- **DISCORD:** Commands, Automations, Announcer
- **SERVICES:** Game Tracker, Patchy, Sweep, Lookup
- **MEDIA:** Recordings, Rewind
- **SYSTEM:** SwiftMesh *(shown permanently when multi-node or Ruru is configured; discoverable via Settings when Standalone)*, Settings
- **FOOTER:** Preferences

### Sidebar & Mobile Behaviour
- Navigation rows use compact, consistent height (`36–38px`), subtle uppercase section labels (`11px`), and aligned `16px` icons.
- The navigation list scrolls independently of the main content and pinned footer, with subtle scroll-fade affordances when overflowing.
- On mobile (`≤ 880px`), every available destination is accessible in the slide-over drawer.
- Existing URL hashes (`#welcome`, `#moderation`, `#events`, `#automations`, etc.) remain functional and route directly to the corresponding Automations hub tab.

### Standard Page Anatomy (6 Regions)
Every WebUI destination follows a shared 6-region vertical composition defined in `css/design-system.css` (`--page-header-height: 44px`, `--page-region-gap: 16px`, `--page-section-gap: 20px`). Omit regions a page does not need—never render empty placeholder blocks solely to pad alignment:

1. **Page Header (`.section-sticky` → `.section-sticky-row`):** Identical `44px` minimum height, `16px` bottom margin, `36×36px` feature icon tile (`10px` radius), `21px / 650` title (`10px` icon-to-title gap), optional `.scope-pill`, and right-aligned **page-level actions only** (`.section-actions`: primary CTA, global refresh/export/clear, or server scope picker). Never place content search fields inside the Page Header.
2. **Page Toolbar (`.page-toolbar`, optional):** View-level mode switcher directly beneath the header (e.g. Expressions `Emojis | Soundboard` `.segmented` control).
3. **Page Summary (`.ub-status` / `.page-summary`, optional):** Compact KPI strip with uniform `16px` bottom margin. Pages whose first region after the header is Page Summary align at the exact same vertical offset across destinations.
4. **Page Navigation & Content Filters (`.page-filters` / `.page-filters-stack`, optional):** Search field (`.search-field`), sort/filter dropdowns, sub-tabs (`.tab-strip`), and `.filter-chip` rows directly above Main Content.
5. **Main Content (`.gt-shell` / `.settings-shell` / `.wiki-shell`):** Uniform section headings (`.ub-group-head h2` and `.ub-group-label`: `13px / 600`, `color: var(--muted)`, `Title · Count` grammar) above `.ub-group-card` / `.ub-list` surfaces.
6. **Contextual Drawers, Dialogs & Footer Actions (optional):** Opaque `--dlg-bg` modals (`#modalOverlay`, `#confirmOverlay`) and contextual sync/footer bars.

### Automations Hub
- Consolidates **All | Rules | Moderation | Welcome Flow | Events** inside a **single unified `#automationsView` page shell** with one stationary sticky header and one compact, content-width segmented control (`display: inline-flex; width: fit-content; max-width: 100%`) supporting `ArrowLeft` / `ArrowRight` / `Home` / `End` keyboard navigation.
- **Stationary page identity (Apple macOS HIG toolbar pattern):** All five tabs share a 3-column grid header (`grid-template-columns: 1fr auto 1fr`, `48px` height): orange **Automations** title on the left, the compact segmented control mathematically centered in the middle (`All | Rules | Moderation | Welcome Flow | Events`), and contextual actions on the right (`+ New Rule`, `Refresh`). On narrow viewports (`≤ 1080px`), the segmented control drops cleanly onto a left-aligned second row. Switching tabs produces `0.0px` shift on the header, segmented control, and 3-column `.ub-status` summary strip.
- **Unified visual grammar across all five tabs:** Modeled on the `All` tab—every tab opens with a 3-column `.ub-status` summary strip, uses `Title · Count` section headings, and renders uniform `36×36` icon tiles with `[Title] [Badge]` inline metadata (`Rule`, `Voice`, `Message`, `Moderation`, `Step 1`–`4`, `On leave`, `Scheduled`) and quiet single-line empty states.
- **Shared automation row grammar:** All tabs use consistent `36×36` semantic leading icon tiles (matching each automation's icon across `All` and its specialised tab, including blue calendar tiles on Server Events), uniform row padding and typography, crisp `:focus-visible` outlines, concise locale-aware timestamps (`14 Dec · 10:52 am` via `formatShortDateTime`), and readable disabled states (`>= 4.5:1` WCAG AA contrast—never blanket low opacity on titles or descriptions).
- **Specialised workflows preserved:** Welcome Flow retains ordered join/leave steps with `Send test` anchored inline on the `Public greeting` row; Moderation retains enforcement overview, templates, and activity; Events retains Discord server events and announcements; Rules retains the `WHEN → IF → THEN` builder and Simulator.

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
- **Filter Chips:** `.filter-chip` + `.filter-chip-count` (`30px` capsule toggle pills with active accent state).
- **Badges & Status:** `.op-status-badge` (6 canonical operational states) and `.badge` (`.is-accent`, `.is-warn`, `.is-danger`).
- **Tooltips:** `[data-tooltip]` (default top placement; add `data-tooltip-pos="bottom"` on header/top-edge controls).
- **Empty States:** `.ub-empty` with optional `.ub-empty-icon`, `.ub-empty-title`, `.ub-empty-sub`, and `.ub-empty-actions`.
- **Tables & Grouped Rows:** `.data-table`, `.ub-group-card`, `.ub-item` / `.ub-item-main` (including WCAG-AA readable `.is-off` state).

### Development Component Gallery
Preview all shared components, variants, and interactive states in Light, Dark, and System appearances at `http://127.0.0.1:4179/components` when running `node Tools/AdminPreview/server.js`. The gallery (`Tools/AdminPreview/components.html`) lives outside `Resources/admin` and is **never** exposed by `AdminWebServer.swift` in production.

### Forms, Controls & Feedback
- **Selects:** Always apply `appearance: none; -webkit-appearance: none;` consistently with a single custom chevron—never double chevrons.
- **Booleans:** Use toggle switches for immediate on/off states and a single custom-styled checkbox for multi-select form options.
- **Save feedback:** Auto-saving toggles (e.g., Settings) must show a quiet, brief `"Saved"` confirmation toast/indicator. Multi-field forms and modals use explicit `Cancel` and `Save`.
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
- Every toggle, icon button, and select must have an accessible name (`aria-label` or associated `<label>`).

### Standby WebUI (`standby.html`)
- Remains intentionally calm and read-only with no admin sidebar or mutation controls.
- Uses **Standby** (or **Worker**) terminology consistently, aligns surface tokens with light/dark appearance and subtle Aurora tint, and—when Ruru or cluster status provides an authoritative, credential-free HTTP/HTTPS Primary WebUI origin—surfaces a safe link pointing operators to the active Primary's website.

---

## 10. Frontend Architecture & Packaging

The Admin WebUI uses vanilla HTML, CSS, and JavaScript (no external frontend framework or build pipeline) packaged as a folder reference (`Sources/SwiftBot/Resources/admin`) inside `SwiftBot.app/Contents/Resources/admin/`.

### Directory Structure
```text
Sources/SwiftBot/Resources/admin/
├── index.html                   # Application shell, views markup, and remaining legacy view controllers
├── standby.html                 # Restrained read-only Standby / Worker status page
├── css/
│   ├── base.css                 # Tokens, themes, Aurora wallpaper, base layout
│   ├── components.css           # Controls, fields, dialogs, modals, shared cards
│   └── refinements.css          # Operational status badges, Automations hub tabs, scope pills, responsive overrides
├── js/
│   ├── state.js                 # Controlled application state store (SwiftBotStore) & stale-response sequence tokens
│   ├── api.js                   # Shared API layer (SwiftBotAPI): safe JSON parsing, 401 hook, no mutation retries
│   ├── lifecycle.js             # Feature view lifecycle manager (SwiftBotLifecycle): activate/deactivate & timer cleanup
│   ├── utils.js                 # Formatting, media URLs, image fallbacks, save-status pill, edit guards, trigger helpers
│   ├── status.js                # Six-state operational status taxonomy & Overview health labels
│   ├── components/
│   │   ├── dialogs.js           # Shared modal & confirmation dialog lifecycle (Tab trap, Escape, focus restoration)
│   │   └── palette.js           # Command Palette (⌘K / Ctrl+K) with keyword aliases & dialog semantics
│   └── views/
│       ├── automations-hub.js   # Consolidated Automations hub (All | Rules | Moderation | Welcome Flow | Events)
│       ├── activity.js          # Unified Activity feed, filters, search, export, and lifecycle-managed refresh
│       ├── swiftmesh.js         # SwiftMesh cluster map, nodes, Ruru ownership, handover test, lifecycle polling
│       └── preferences.js       # User Preferences (theme, wallpaper, accent, density, motion, passkeys)
└── assets/                      # Static icons, Lucide, HLS.js, node-role.js
```

### Resource Serving & Security
- `AdminWebServer.swift` serves `/css/<name>.css`, `/js/<name>.js`, `/js/components/<name>.js`, and `/js/views/<name>.js` via strict filename allowlist regexes (`^[a-z0-9-]+\\.(css|js)$`), rejecting path traversal (`..`, `/`), with explicit UTF-8 MIME types and `Cache-Control: no-cache` so app updates never serve stale assets.
- Content Security Policy (`script-src 'self' 'nonce-...'`, `style-src 'self' 'unsafe-inline'`) remains strict without weakening.
- `Tools/AdminPreview/server.js` serves the exact same files directly from disk for rapid UI iteration.

### Worked Example: Adding or Modifying a Feature View
1. **Locate the module:** Edit an existing view in `Resources/admin/js/views/<feature>.js` (or create a new `js/views/<feature>.js` and register `<script src="/js/views/<feature>.js"></script>` in `index.html`).
2. **State & API:** Keep feature-specific state private inside the module. Use `SwiftBotAPI.getJSON(url, { channel: '<feature>' })` to prevent stale out-of-order responses, and `SwiftBotAPI.postJSON(...)` for mutations (never auto-retry mutations). Show save confirmation via `showSaveStatus('saved', 'Saved')` only after backend confirmation.
3. **Lifecycle:** Register cleanup hooks with `SwiftBotLifecycle.registerView('<feature>', { deactivate() { ... } })` and use `SwiftBotLifecycle.setViewInterval` / `setViewTimeout` so timers stop automatically when navigating away.
4. **UI & Status:** Reuse `operationalStatusBadge(...)`, `showModal(...)`, `confirmDestructive(...)`, and `.scope-pill`. Add new styles to `css/components.css` or `css/refinements.css`—never add inline `<style>` blocks to `index.html`.
5. **Verify:** Run `node --test Tools/AdminPreview/webui_unit_tests.mjs`, `xcodebuild test -only-testing:SwiftBotTests/AdminWebCopyTests` (asserts `Bundle.main` resource packaging), and inspect desktop + mobile + Standby via `node Tools/AdminPreview/server.js`.


