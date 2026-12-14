# SwiftBot 2.1.0

## Expressions library hub
- Adds a unified Expressions hub in the WebUI for managing Discord server emojis and soundboard clips.
- Tracks 30-day usage, server capacity (static and animated limits), favourites, rotation protection, and collections.
- Adds local Vault backup and off-server archiving, guided Swap flows, audio import/preview, and rename suggestions for unclear names.

## WebUI design system & page layout architecture
- Consolidates WebUI tokens and shared primitives in `css/design-system.css` across buttons, icon buttons, inputs, dropdowns, search fields, segmented controls, tab strips, filter chips, badges, tables, list rows, tooltips, and empty states.
- Fixes missing dropdown chevrons and double-bordered search fields caused by legacy CSS overrides, and refactors Expressions and Activity to consume shared primitives directly.
- Establishes a consistent 6-region page anatomy (Header, Toolbar, Summary, Filters, Main Content, Drawers/Dialogs) with uniform `44px` page headers, aligned summary strips, and consistent section headings across all destinations.
- Extracts modular WebUI stylesheets and view controllers (`js/state.js`, `js/api.js`, `js/lifecycle.js`, `js/status.js`, `js/views/*`) with a dev-only component gallery in `Tools/AdminPreview`.

## SwiftMesh & Ruru reliability
- Overhauls the WebUI SwiftMesh view with live topology mapping, node health, Ruru ownership visibility, and operator controls.
- Clarifies Ruru unreachable handling and separates node health diagnostics from peer availability across Overview, SwiftMesh, and Standby views.

## Beta and known issues
- Ruru support remains beta; some pairing and recovery flows need further live validation.

Build: 2026121416. ShipHook owns signing, notarization, release artifacts and the live Sparkle feed.
