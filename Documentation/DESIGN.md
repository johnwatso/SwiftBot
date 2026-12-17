---
version: alpha
name: SwiftBot SwiftMesh
description: Native macOS design guidance for SwiftBot, using SwiftMesh as the forward-looking interface baseline.
colors:
  primary: "#F5F5F7"
  secondary: "#A1A1AA"
  tertiary: "#8E8E93"
  neutral: "#0B0B0D"
  surface: "#1C1C1E"
  surface-raised: "#242426"
  surface-muted: "#2C2C2E"
  stroke: "#3A3A3C"
  accent: "#005FB8"
  on-accent: "#FFFFFF"
  success: "#30D158"
  warning: "#FFD60A"
  attention: "#FF9F0A"
  danger: "#FF453A"
  info: "#64D2FF"
typography:
  title:
    fontFamily: SF Pro Display
    fontSize: 22px
    fontWeight: 600
    lineHeight: 28px
    letterSpacing: 0em
  section-title:
    fontFamily: SF Pro Text
    fontSize: 13px
    fontWeight: 600
    lineHeight: 18px
    letterSpacing: 0em
  body:
    fontFamily: SF Pro Text
    fontSize: 13px
    fontWeight: 400
    lineHeight: 18px
    letterSpacing: 0em
  caption:
    fontFamily: SF Pro Text
    fontSize: 11px
    fontWeight: 400
    lineHeight: 14px
    letterSpacing: 0em
  caption-strong:
    fontFamily: SF Pro Text
    fontSize: 11px
    fontWeight: 600
    lineHeight: 14px
    letterSpacing: 0em
  metric:
    fontFamily: SF Pro Text
    fontSize: 17px
    fontWeight: 600
    lineHeight: 22px
    letterSpacing: 0em
rounded:
  xs: 4px
  sm: 6px
  md: 8px
  lg: 10px
  xl: 12px
  xxl: 18px
spacing:
  xs: 4px
  sm: 6px
  md: 8px
  lg: 10px
  xl: 12px
  xxl: 16px
  section: 20px
components:
  app-background:
    backgroundColor: "{colors.neutral}"
    textColor: "{colors.primary}"
  section-panel:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.primary}"
    rounded: "{rounded.xl}"
    padding: 12px
  metric-tile:
    backgroundColor: "{colors.surface-raised}"
    textColor: "{colors.primary}"
    typography: "{typography.metric}"
    rounded: "{rounded.md}"
    padding: 9px
  row-surface:
    backgroundColor: "{colors.surface-muted}"
    textColor: "{colors.primary}"
    typography: "{typography.body}"
    rounded: "{rounded.md}"
    padding: 8px
  status-pill:
    backgroundColor: "{colors.surface-raised}"
    textColor: "{colors.primary}"
    typography: "{typography.caption-strong}"
    rounded: "{rounded.xs}"
    padding: 6px
  metadata-label:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.secondary}"
    typography: "{typography.caption}"
    rounded: "{rounded.xs}"
    padding: 4px
  quiet-metadata:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.tertiary}"
    typography: "{typography.caption}"
    rounded: "{rounded.xs}"
    padding: 4px
  hairline:
    backgroundColor: "{colors.stroke}"
    textColor: "{colors.primary}"
    rounded: "{rounded.xs}"
    height: 1px
  primary-action:
    backgroundColor: "{colors.accent}"
    textColor: "{colors.on-accent}"
    typography: "{typography.body}"
    rounded: "{rounded.xl}"
    padding: 12px
  topology-chip:
    backgroundColor: "{colors.surface-muted}"
    textColor: "{colors.primary}"
    typography: "{typography.body}"
    rounded: "{rounded.md}"
    padding: 9px
  connection-badge:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.primary}"
    typography: "{typography.caption}"
    rounded: "{rounded.xl}"
    padding: 7px
  status-success:
    backgroundColor: "{colors.success}"
    textColor: "{colors.neutral}"
    typography: "{typography.caption-strong}"
    rounded: "{rounded.xl}"
    padding: 6px
  status-warning:
    backgroundColor: "{colors.warning}"
    textColor: "{colors.neutral}"
    typography: "{typography.caption-strong}"
    rounded: "{rounded.xl}"
    padding: 6px
  status-attention:
    backgroundColor: "{colors.attention}"
    textColor: "{colors.neutral}"
    typography: "{typography.caption-strong}"
    rounded: "{rounded.xl}"
    padding: 6px
  status-danger:
    backgroundColor: "{colors.danger}"
    textColor: "{colors.neutral}"
    typography: "{typography.caption-strong}"
    rounded: "{rounded.xl}"
    padding: 6px
  status-info:
    backgroundColor: "{colors.info}"
    textColor: "{colors.neutral}"
    typography: "{typography.caption-strong}"
    rounded: "{rounded.xl}"
    padding: 6px
---

## Current native console baseline — 2026-12-15

The console Overview is the user-approved visual baseline for new native UI.
Its styling takes precedence over the older SwiftMesh density and token examples
below: preserve the large system title, 36pt page gutters, generous section
spacing, quiet glass surfaces, rounded panels, and service cards.

- Reuse `ConsolePageHeader`, `ConsoleSection`, `consoleSurface`, and
  `ConsoleFormStyle` for the main window rather than inventing page styles.
- Match Overview’s 1120pt maximum content width and 32pt top / 40pt bottom insets.
- Give each group one surface. In console settings, put the heading directly
  above a single group of `ConsoleSettingRow` rows with inset dividers. Put
  the footer below that group. Use a short caption for row-specific guidance.
- On Overview, place Services and its summary above the four clickable cards.
  Leave the service glyphs unboxed. Keep the host summary, Quick Actions and
  System as individual panels. SwiftMesh keeps its topology nodes distinct
  and uses plain rows for health, activity and diagnostics within each panel.
- Preserve the custom sidebar, the View menu visibility command, keyboard
  focus and system sidebar size. Respect Reduce Motion for navigation,
  disclosures and setup. Give switches hidden labels that name the setting.
- Give core services their own sidebar destination. Discord owns bot credentials,
  connection settings, server access, and connection diagnostics.
  General Settings retains app preferences. Overview service cards open the
  corresponding page.
- Recordings owns local recording folders, availability, scanning, and Fast
  Start output settings. Its Web Interface counterpart owns browsing/playback.
- Keep Activity’s controls visible above a scrolling event list, using the same
  header and surface as the rest of the console.
- Let headers stack their accessories, diagnostic sections stack vertically,
  and summary facts wrap when space is limited. Retain the normal wide layout.
- Service warnings must show their complete detail and a named review action.
- Ruru reachability warnings appear on Overview as well as SwiftMesh. Say
  "unreachable from this Mac", distinguish an unexpired local lease from missing
  permission, and show reachable restart recovery separately. Mirror the facts
  on the WebUI Overview and backup-node status page without exposing credentials.
- Separate local web transport, public access transport, and HTTPS policy.
  A Cloudflare HTTPS endpoint does not imply the local listener uses TLS.
- Keep API tokens, passwords, and shared secrets out of inline settings fields.
  Show credential status and Add / Manage / Replace controls; edit a sheet draft
  and commit only after Save or successful verification. Cancel must preserve
  the existing credential, and replacements must retain relevant warnings.
- Use semantic SwiftUI colors and system typography. Preserve the native sidebar
  and the existing cluster and authentication safeguards.

The older guidance below remains useful for semantic colors and native controls;
its smaller titles and denser section metrics are historical, not the target for
the new console.

## Native Integrations

Companion Apps comes first, followed by Game Tracking and Expression Providers.
Each `IntegrationRow` is a single button with a 32pt icon, name, short description,
one connection status and a chevron. Keep switches and credentials in the
configuration sheet. An app can be off while paired. A provider can be enabled
before its first connection check.

To add a companion, extend `CompanionApp` in `IntegrationsSettingsView.swift`,
supply its status and sheet in the two exhaustive switches, and bundle an
image set named after the app with the suffix `Icon`. Use `IntegrationSheet`
for the fixed header, scrolling grouped form and trailing actions. Keep the
action labels consistent with how changes are applied. Highlighter uses
Cancel and Save for a draft. SwiftMiner applies pairing actions immediately
and uses Done.

The macOS asset catalog selects the appearance for each row and sheet.
Export Default and Dark at 48pt, 1x and 2x in Icon Composer using the
companion's own source. The current artwork comes from
[Highlighter.icon](https://github.com/maxhewett/Highlighter/tree/4e957b4b9f96fe1cff8acac40d834024e9416a04/Highlighter.icon)
and [SwiftMiner.icon](https://github.com/johnwatso/SwiftMiner/tree/3b30d5b993cd8e653b245c7ddab4270be71b7397/SwiftMiner.icon).
Game provider descriptors can supply a logo asset, such as the
[finals.id mark](https://finals.id/favicon.svg), and fall back to their SF Symbol.
Expression providers use their existing catalog logos.

## SwiftMesh pairing

SwiftMesh settings lead with the Ruru connection. Do not expose manual role,
peer address, port, transport-secret, handback or work-sharing configuration
as the normal setup flow. Existing configurations continue to operate; adding
a backup through Ruru remains unavailable until enrollment and initial sync
are implemented. Ruru connectivity alone must not be described as a ready
backup.

Recording sharing remains a separate local choice and requires Ruru operator
approval of the website. Connecting a server must not silently enable sharing.

## Native console during failover

A standby remains a manageable Mac. General appearance, app updates, startup,
local sign-in, website/tunnel configuration, recording storage/sharing and local
companion pairing remain available regardless of bot ownership. Shared Discord
credentials, Discord OAuth/access policy and game-provider settings remain
managed by the active Primary. Work Sharing policy follows runtime ownership,
including a promoted backup, rather than the configured Primary role.

Apply restrictions to the affected control or shared group, never an entire
mixed settings page. Explain which settings sync and which belong to this Mac.
The full setup wizard stays on the active Primary because it can replace shared
bot configuration. A token REST connection probe is safe on standby; the
permission-check sheet stays guarded because it also offers Kick & re-invite.

Overview and Discord use the same lifecycle wording. Active standby services can be
stopped while Discord is disconnected; a promoted backup stops the bot, and a
returning Primary waiting for ownership offers Retry Start and Stop Recovery.
Host configuration starts with bot-running intent off. Only an explicit Start
or the completed autostart path enables ownership acquisition. A settings save
after Stop cannot restart acquisition; a grant arriving after Stop is returned.
Eligible Ruru ownership recovery resumes after settings reconciliation and
after demotion, without restoring the removed peer-health election.

Started Ruru-backed standbys retry ownership every five seconds after local
preflight; workers and stopped nodes do not participate. SwiftMesh and Overview
show checking, a specific blocker, or Ready — ownership required. Running the
listener alone is never takeover readiness. Ordinary standbys waiting for Ruru
do not display the returning Primary's Retry Start state.

A previously validated snapshot remains usable after its owner disappears;
snapshot age and reported operational readiness remain diagnostics. Configuration
and credential imports block activation, and the final post-grant check returns
the grant if local installation is still in progress. Preferred Primary remains
advisory. Coordinated handback is supported, but automatic return scheduling is
still a separate migration item after peer monitoring removal.

Host controls do not grant ownership or bypass output deadlines. Shared editing
from any node and a richer standby website are a subsequent phase; the existing
browser mutation guard remains in place.

## Standby WebUI

The standby homepage is a small status surface with role, bot control, Discord
connection and recording guidance. It has no admin sidebar, locked feature tabs
or promotion/settings controls. Use quiet rounded surfaces and system typography
in light/dark appearance. The active Primary's website owns administration and
combined recording browsing; the normal WebUI returns here automatically when
runtime ownership permits it. Status remains useful during demotion/recovery
without claiming that this Mac is ready to send output.

## Overview

SwiftBot is a native macOS control surface for running a Discord bot. The preferred visual baseline is the SwiftMesh interface: calm, dense, operational, and distinctly Apple-platform-native.

The UI should feel like a modern macOS diagnostics panel rather than a marketing dashboard. It should help an operator scan status, spot trouble, and act with confidence. Use SwiftMesh as the styling reference for new app surfaces unless a more specific feature context says otherwise.

Core qualities:

- Native macOS first, with SwiftUI controls and Apple Human Interface Guidelines as the floor.
- Compact information density with clear hierarchy, not oversized web sections.
- Semantic color and iconography that explain runtime state.
- Low-contrast materials, quiet borders, and small depth cues.
- Direct, operational copy. Prefer labels like "Primary", "Failover", "Leader Term", and "Avg Latency" over promotional language.

## Colors

The color tokens describe the dark-mode visual baseline visible in SwiftMesh. In implementation, prefer SwiftUI semantic colors and materials so the interface adapts correctly to light mode, dark mode, vibrancy, accessibility contrast, and user accent settings.

- **Primary:** main text and important values. In SwiftUI, use `.primary`.
- **Secondary:** subtitles, metadata, icons, and less urgent labels. In SwiftUI, use `.secondary`.
- **Tertiary:** quiet dividers, timestamps, and extra metadata. In SwiftUI, use `.tertiary` when available.
- **Surface:** panel backgrounds. In SwiftUI, prefer `.ultraThinMaterial`, `.thinMaterial`, `.regularMaterial`, or low-opacity `Color.primary` fills depending on the surrounding view.
- **Stroke:** hairline outlines. In SwiftUI, use `.white.opacity(0.10)` on material surfaces or `Color.primary.opacity(0.06...0.12)` on flat surfaces.
- **Accent:** primary commands and selected state. In SwiftUI, prefer `.accentColor`; the token uses a slightly deeper blue so static documentation examples maintain accessible contrast.
- **Success, warning, attention, danger, info:** runtime state colors. Use sparingly and pair with labels or SF Symbols so state is not communicated by color alone.

SwiftMesh often uses `Color.primary.opacity(0.02...0.12)` for nested surfaces. Keep that approach: subtle layers read better than saturated fills.

## Typography

Use system typography only. Do not introduce custom fonts.

Preferred SwiftUI styles:

- Screen title: `.title2.weight(.semibold)`
- Section title: `.headline.weight(.semibold)`
- Row title: `.subheadline.weight(.semibold)`
- Body and row metadata: `.subheadline`, `.caption`, `.caption2`
- Numeric metrics: `.headline.weight(.semibold).monospacedDigit()` or `.caption.monospacedDigit()`
- Logs, IDs, and machine output: `.caption.monospaced()` or `.system(.caption, design: .monospaced)`

Keep letter spacing at the system default. Avoid all-caps except compact role badges where the state must read as a label.

## Layout

Use System Settings and SwiftMesh-style dashboard structure:

- Scrollable vertical page with `VStack(alignment: .leading, spacing: 16...20)`.
- Page padding around `16...20pt`.
- Adaptive metric grids with minimum tile widths around `140...160pt`.
- Two-column diagnostic rows only when width supports them; collapse or stack on narrower contexts.
- Split-pane layouts for navigation-heavy surfaces and editor workflows.
- Fixed-size operational elements, such as topology chips and metric tiles, should have stable dimensions so live data does not shift the layout.

Avoid landing-page composition, hero sections, decorative card grids, web-style side gutters, custom scrollbars, and large empty promotional panels.

## Elevation & Depth

Depth is subtle:

- Prefer material backgrounds for major settings and preference cards.
- Prefer low-opacity fills for dashboard sections inside an already material-backed app shell.
- Use 1pt strokes to define edges.
- Use shadows rarely and lightly, such as `Color.black.opacity(0.03), radius: 2, y: 1` for SwiftMesh panels.
- Do not use decorative gradient orbs, bokeh, or ornamental glow effects for ordinary app screens.

The standard hierarchy is: app background, section panel, row or tile surface, status badge.

## Shapes

Use continuous rounded rectangles and capsules:

- Dense rows and topology chips: `8pt`
- Map and nested containers: `10pt`
- Section panels and alert panels: `12pt`
- Preference cards and broader glass surfaces: `18pt`
- Role badges and status pills: `Capsule`

Avoid very large radii on compact controls. The app should feel precise and native, not pillowy.

## Components

### Section Panels

Use `SwiftMeshSection` as the reference shape: icon plus title, 12pt padding, 10pt internal spacing, low-opacity fill, subtle stroke, and a tiny shadow. Sections group related operational data and should not contain another full card unless the nested element is a true repeated row, tile, map, or modal-like surface.

### Metric Tiles

Metric tiles should show a short label, a strong value, an SF Symbol, and a compact subtitle when useful. Values should use monospaced digits. Colors should mark state or category, but the label and subtitle must carry the meaning.

### Status Rows

Rows should be scannable: leading icon or status dot, primary label, secondary metadata, optional trailing metric. Keep vertical padding near 7...8pt and background opacity quiet.

### Topology Views

SwiftMesh topology views should stay diagrammatic and useful. Node chips, connection lines, latency badges, and health colors are appropriate. Keep node labels readable, avoid animation that competes with status, and ensure disconnected states remain visible but muted.

### Buttons

Use native SwiftUI button styles:

- `.borderedProminent` for primary destructive or operational commands after confirmation.
- `.bordered` for secondary commands.
- `.borderless` for inline icon utilities.
- Custom glass button styles only where the app already uses them, such as sticky save actions.

Buttons should use SF Symbols when the action benefits from immediate recognition.

## Do's and Don'ts

Do:

- Use SwiftMesh as the reference for app-wide dashboard and settings styling.
- Keep UI dense, native, and operational.
- Use SF Symbols for role, machine, connection, health, and action cues.
- Pair every status color with text or an icon.
- Use semantic SwiftUI colors and materials in code, even when DESIGN.md tokens provide static reference values.
- Keep copy factual and short.

Don't:

- Do not convert SwiftBot into a web-style UI or introduce external UI frameworks.
- Do not use hard-coded hex colors in SwiftUI unless there is a narrow, documented reason.
- Do not use decorative gradients, large hero blocks, or marketing copy inside the app.
- Do not communicate critical cluster state by color alone.
- Do not bury dangerous actions without confirmation.
- Do not let live metrics resize panels or push controls around.
