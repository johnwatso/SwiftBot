# SwiftBot WebUI Audit & Refinement — Post-Implementation Debrief

**Date:** 2026-12-12  
**Scope:** Admin WebUI (`Sources/SwiftBot/Resources/admin/index.html`), Standby WebUI (`Sources/SwiftBot/Resources/admin/standby.html`), Swift automation validation (`Sources/SwiftBot/Models/Automations.swift`), WebUI Design System (`Documentation/WEBUI_DESIGN.md`), AdminPreview tooling (`Tools/AdminPreview/`), and regression tests (`Tests/SwiftBotTests/AdminWebCopyTests.swift`).

---

## 1. Executive Summary

Following an independent Human Interface & UX Design Audit of SwiftBot's WebUI across desktop (`1440×900`), mobile (`390×844`), light/dark modes, realistic/problematic dev fixtures, and Standby mode (`STANDBY=1`), we executed a targeted refinement pass focused on:

1. **Functional correctness & operational reliability** (triaging production vs. backend vs. preview/fixture causes before changing code).
2. **A unified 6-state operational status taxonomy** separating configuration state from runtime health, paired with an actionable Overview health summary.
3. **A cleaner 5-group sidebar & consolidated Automations hub** (`All | Rules | Moderation | Welcome Flow | Events`) that preserves `Lookup`, `Rewind`, specialised editors, and all existing routes/deep links.
4. **A formal WebUI design system** (`Documentation/WEBUI_DESIGN.md`) complementing `Documentation/DESIGN.md`, preserving the Aurora aesthetic, Game Tracker previews, Automation Simulator, Rewind experience, and restrained Standby page.

---

## 2. Root-Cause Triage Summary

Every reliability issue flagged in the audit was triaged to its true source before modifying production code:

| Issue | Origin | Resolution |
|---|---|---|
| Leaked `#modalBody` `change` listener causing Game Tracker crash | **Production WebUI** (`index.html`) | Bound `validate` directly to `#musicWatchEnabled` and `#musicWatchSelect` with null guards instead of `#modalBody`. |
| Recording playback requesting `/&quality=original` (404) | **Preview Fixtures + Production Guard** (`fixtures.js`, `index.html`) | Added valid preview `streamURL` in `fixtures.js`; hardened `mediaMP4URL()` to guard empty URLs and handle `?` vs `&`. |
| Passkey preferences printing raw `JSON.parse` error on 404 | **Production WebUI + Preview** (`index.html`, `server.js`) | Hardened `passkeyRequest()` to safely parse text/JSON and return clean messages; added `/auth/passkeys/list` & `/remove` stubs in `server.js`. |
| Broken avatar (`missing.png`) showing empty green circle | **Production WebUI** (`index.html`) | Added `applyBrokenImageFallbacks()` and removed `loading="lazy"` on small voice avatars so initials fallbacks display reliably. |
| Recordings *Recent* date groups out of chronological order | **Production WebUI + Fixtures** (`index.html`, `fixtures.js`) | Sorted items descending by `modifiedAt` in `renderRecordingsView()` and in `fixtures.js`. |
| `"Who was there"` omitting `Gabe` & misleading empty-filter hint | **Production WebUI** (`index.html`) | Unioned `item.people` with `userTimezones.members` and updated empty-state copy to account for active person filters. |
| Analytics `Clips recorded` out of order & `3443h ...` truncation | **Production WebUI + Preview** (`index.html`, `server.js`) | Sorted `clipsByGame` descending; formatted `anDuration()` with `toLocaleString()` (omitting minutes at `>= 100h`); preserved scroll on period switches. |
| Version mismatch (`1.27.0` vs `1.26.3`) | **Preview Fixtures** (`fixtures.js`) | Aligned `config.general.appVersion` (`1.27.0`) and `appBuild` (`2026100212`) with `updates`. |
| Game Tracker saying `Tracking 3 players` with 4 enabled | **Preview Fixtures** (`fixtures.js`) | Aligned `statusText`, `enabledPlayerCount`, and `totalPlayerCount` to `4`. |
| Sweep rule saying `never run` despite failed run `1d ago` | **Preview Fixtures + Production UI** (`fixtures.js`, `index.html`) | Set `lastRunAt` in fixture and updated `renderSweepView()` to reflect latest failed report status when present. |
| Automation `Check` accepting empty `sendMessage` & `Reply` on voice triggers | **Swift Backend + Preview** (`Automations.swift`, `server.js`) | Strengthened `Automations.Rule.validate()` & `Step.validate()` and mirrored checks in `server.js`. |
| Non-message triggers defaulting `Send to` = `Reply` | **Production WebUI** (`index.html`) | Added `defaultSendTargetForTrigger()` & `allowedSendTargetsForTrigger()` and normalized targets on trigger change. |
| Moderation failure using neutral grey icon | **Production WebUI** (`index.html`) | Styled `error` / `warning` / `ok` moderation activity entries with semantic red/amber/green icons. |
| Channel picker saying `"No channels match"` for chosen channels | **Production WebUI** (`index.html`) | Updated `mountAnnouncerChannelPicker()` to display `"Already selected"` when query matches an already-added channel. |

---

## 3. Summary of Changes by File

- **[Documentation/WEBUI_DESIGN.md](Documentation/WEBUI_DESIGN.md)** *(new)* — Formal WebUI design specification covering philosophy, native/web relationship, typography, spacing, light/dark/Aurora color tokens, 6-state operational status taxonomy, Lucide iconography, navigation & Automations hub patterns, cards/modals/forms, data visualization, accessibility, and Standby UI.
- **[Sources/SwiftBot/Models/Automations.swift](Sources/SwiftBot/Models/Automations.swift)** — Enforced validation for non-empty `sendMessage` payload (content, AI prompt, or embed), valid `replyToTrigger` / `modifyMessage` trigger compatibility, and required `channelId` for `specificChannel`.
- **[Sources/SwiftBot/Resources/admin/index.html](Sources/SwiftBot/Resources/admin/index.html)**:
  - **Operational Status & Overview:** Added shared `OPERATIONAL_STATUS` helpers; moved actionable `Needs attention · N issue(s)` inline inside *Bot status* (preserving count across freshness refreshes); replaced duplicated nested detail cards with flat non-duplicated diagnostic rows and a `Show details` ↔ `Hide details` toggle; updated Patchy editor header to show `Failed` + top error notice on failing targets; separated SwiftMesh node health from peer health, moved `Term N` to Details, merged duplicate Ruru cards, and standardized `Primary` / `Standby` / `Worker` terminology.
  - **Navigation & Automations Hub:** Reorganized sidebar into **Monitor** (*Overview*, *Activity*, *Analytics*), **Discord** (*Commands*, *Automations*, *Announcer*), **Services** (*Game Tracker*, *Patchy*, *Sweep*, *Lookup*), **Media** (*Recordings*, *Rewind*), **System** (*SwiftMesh* — hidden in standalone without Ruru, discoverable via *Settings*, *Settings*), and **Footer** (*Preferences* with chevron). Unified icons on Lucide (1:1 parity), compacted desktop sidebar spacing for `1440×900`, expanded `⌘K` with keyword aliases, and built the tabbed Automations hub (**All | Rules | Moderation | Welcome Flow | Events**) with plain-English rule summaries.
  - **Design System & Mobile Polish:** Enforced opaque frosted modals, retired `.bg-stream` while preserving Aurora, reduced `<main>` landmarks to 1, added hover tooltips and mobile right-edge label alignment on Analytics charts, fixed SwiftMesh mobile node-row wrapping, and added balanced `auto-fit` KPI grids.
- **[Sources/SwiftBot/Resources/admin/standby.html](Sources/SwiftBot/Resources/admin/standby.html)** — Updated badge to `Standby`, added subtle light/dark Aurora ambient backdrop, surfaced optional Primary node name and clickable Primary WebUI link when provided by `/live`, and clarified 10-second auto-refresh cadence.
- **[Tests/SwiftBotTests/AdminWebCopyTests.swift](Tests/SwiftBotTests/AdminWebCopyTests.swift)** — Added `testAutomationValidationRejectsIncompleteAndIncompatibleSteps` and `testWebUIRegressionGuardsAndNavigationStructure`.
- **[Tools/AdminPreview/server.js](Tools/AdminPreview/server.js) & [Tools/AdminPreview/fixtures.js](Tools/AdminPreview/fixtures.js)** — Aligned fixture consistency and added validation + passkey preview endpoints.

---

## 4. Verification Results

- **Xcode Build & Test Suite:**
  - `AdminWebCopyTests`, `SidebarLayoutTests`, `AutomationModerationPrecedenceTests`, and `AutomationRecoveryTests`: **67/67 passed, 0 failures**.
  - Final post-polish run of `AdminWebCopyTests`: **9/9 passed, 0 failures**.
- **Live Browser Verification (`Tools/AdminPreview/server.js`):**
  - Verified desktop (`1440×900`), mobile (`390×844`), and Standby mode (`http://127.0.0.1:4181`) with **0 JS console errors**.
  - Confirmed: 5-group sidebar, `⌘K` `"wiki"` → *Lookup*, Overview inline attention + `Hide details` flat diagnostics, Gabe avatar fallback (`G`), Automations **All** tab + voice-join defaults + `Check` validation, opaque Music Link Watcher modal + Game Tracker `Tracking 4 players`, Patchy `Failed` modal header, Recordings chronological order + `Gabe` filter, Analytics `3,443h` + descending `Clips recorded`, Passkeys list, mobile SwiftMesh node wrapping, and Standby `Standby` badge + Aurora tint.

---

## 5. Follow-Ups & Notes

1. **Native `<select>` chevron rendering across browsers:** We added `appearance: none !important` and `select::picker-icon { display: none; }`; if any specific WebView/Chromium build still paints a UA arrow alongside `--ub-chevron`, consider replacing `--ub-chevron` with a wrapper chevron or custom combobox component consistently.
2. **Long-term maintainability of `index.html`:** At ~22.5k lines, splitting CSS, JS modules, and templates into build-bundled or modular assets under `Resources/admin/` would make future WebUI work significantly easier to maintain and test.
3. **Pre-existing untracked workspace duplicates:** `git status` shows pre-existing `* 2.*` duplicate files (e.g., `standby 2.html`, `RecordingCoordinationTests 2.swift`, etc.) unrelated to this audit; they were intentionally left untouched.
