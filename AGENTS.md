# SwiftBot Agent Notes

Read `Documentation/AI_CONTEXT.md` first. It is the main architecture and workflow reference for AI agents working in this repo.

This file exists to capture the practical guardrails that agents are most likely to miss: build system boundaries, project generation, versioning, and release metadata discipline.

## Project Shape

- SwiftBot is a native macOS Xcode app built with SwiftUI.
- The app project is generated from `project.yml` using XcodeGen.
- The app links the local Swift package in `Sources/UpdateEngine`. Keep Patchy providers and stores there.
- Do not convert the main app into a Swift package.
- Do not introduce a repo-root `Package.swift`.
- Do not move app files into a package-style layout.

## Build and Test

For the main app, use Xcode tooling:

```sh
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug build
xcodebuild -project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug test
```

Run `xcodegen` after editing `project.yml`:

```sh
xcodegen
```

For the nested UpdateEngine package only, SwiftPM commands are valid inside `Sources/UpdateEngine` when that package is the thing being changed:

```sh
cd Sources/UpdateEngine
swift test
```

Do not use `swift build` or `swift test` as a substitute for validating the app target.

Use [the CI guide](Documentation/TechnicalDebt/CI.md) for locked resolution, lint, notices, witness and manual diagnostic checks. Keep release validation separate from ordinary development. Preserve existing macOS bundle and Keychain identities.

## Scope Discipline

- Keep changes scoped to the user’s request.
- Prefer modifying the relevant SwiftUI view, model, or service directly instead of refactoring unrelated systems.
- Do not introduce new modules, packages, or architectural layers unless the user explicitly asks for that level of change.
- Follow existing Apple-platform patterns in this repo. Avoid web-style UI abstractions and avoid external UI frameworks.

## Versioning

- `MARKETING_VERSION` is user-directed. Do not bump it unless the user explicitly asks.
- `CURRENT_PROJECT_VERSION` is timestamp-based. Update it whenever release/version/build preparation is part of the requested work. Use the local project time at the moment of the change, formatted as `yyyyMMddHH` (example: `2026050813` means 2026 May 8 at 1pm).
- Treat ShipHook/publish/release-prep work like SwiftMiner: refresh the build number before shipping, even when the marketing version stays the same.
- During release prep, run `scripts/validate_sparkle.sh` and act on its warnings, including an outdated bundled `cloudflared`.
- When version metadata changes, keep `project.yml` and `SwiftBot.xcodeproj/project.pbxproj` aligned.
- If release metadata is touched, also verify the live Sparkle feed at `docs/appcast.xml`:
  - `sparkle:shortVersionString` should match `MARKETING_VERSION`.
  - `sparkle:version` should match the generated `CURRENT_PROJECT_VERSION` timestamp.
  - Any visible build references in release notes should match the generated build number.

## Sparkle and Release Metadata

Treat these as release-critical whenever touched:

- `project.yml`
- `SwiftBot.xcodeproj/project.pbxproj`
- `docs/appcast.xml` — the live stable Sparkle feed, owned by ShipHook
- `docs/release-notes/*` — release notes for versions published by ShipHook
- `Website/public/beta/appcast.xml` — the live beta feed
- `Website/public/release-notes/*` — the pre-ShipHook release-note archive

`.github/workflows/deploy-website.yml` overlays `docs/` onto `Website/public/`
(`rsync -a docs/ Website/public/`) and publishes the merged folder to GitHub
Pages, so `docs/` wins wherever both contain the same path. `SUFeedURL` points
at `https://swiftbot.dev/appcast.xml`, which is served from
`docs/appcast.xml`. Do not reintroduce `Website/public/appcast.xml`: it is
always shadowed by the `docs/` copy, so an edit there has no effect on what
users fetch.

Do not break:

- `SUFeedURL`
- `SUPublicEDKey`
- `MARKETING_VERSION`
- `CURRENT_PROJECT_VERSION`
- appcast version/release-note links

If you edit release metadata, build the app and verify the resulting Info.plist values before calling the work done.

## ShipHook API

ShipHook is the service used for SwiftBot publishing and release operations. Treat ShipHook work as release/publish work, including the versioning and Sparkle metadata discipline described above.

ShipHook API base URL:

- `https://shiphook.thehewetts.co.nz/api`

Reference:

- `https://github.com/maxhewett/ShipHook/blob/main/API.md`

Use `/api` in the web UI for interactive docs, token generation, and try-it requests. Automation should authenticate with bearer tokens:

```sh
curl -H 'Authorization: Bearer shiphook_xxx' https://shiphook.thehewetts.co.nz/api/v1/status
```

Important endpoints:

- `GET /api/v1/status` returns the dashboard snapshot; add `?id=REPOSITORY_ID` for one repository runtime status.
- `GET /api/v1/repositories` returns configured repositories, runtime state, recent builds, and recent releases.
- `GET /api/v1/repository?id=REPOSITORY_ID` returns one repository snapshot.
- `GET /api/v1/log?id=REPOSITORY_ID&tail=200` returns a JSON log tail; `tail` is clamped to `1...2000`.
- `POST /api/v1/check` checks for work and may start a build when a repository has a buildable update.
- `POST /api/v1/build` is an alias for `check`.
- `POST /api/v1/pull` pulls the configured branch locally without publishing.
- `POST /api/v1/reclone` deletes and reclones the configured local checkout; requires `repositoryID`.
- `POST /api/v1/restart` requests a soft restart of the ShipHook agent.
- `POST /api/v1/hard-restart` schedules a recovery restart for wedged agents; use only when ordinary endpoints do not respond.
- `GET /api/v1/files/list?repositoryID=REPOSITORY_ID&path=Sources` lists visible checkout files, limited to 200 entries.
- `GET /api/v1/files/read?repositoryID=REPOSITORY_ID&path=README.md` reads a UTF-8 text file from the checkout.

Token management endpoints are `POST /api/auth/tokens` and `POST /api/auth/tokens/revoke`. Tokens are stored hashed and are only shown once. ShipHook records token, build/check, pull, reclone, restart, and hard-restart actions in the web UI audit log.

## Project Generation Rules

- `project.yml` is the source of truth for generated Xcode settings.
- If you change build settings in the generated project, mirror them in `project.yml` unless there is a very specific reason not to.
- Avoid committing unrelated XcodeGen drift.

## Coordination

- Use `Documentation/AI_CONTEXT.md` for architecture, file ownership, cluster safety rules, and UI rules.
- For any **WebUI** work (`Sources/SwiftBot/Resources/admin/`), read `Documentation/WEBUI_DESIGN.md` alongside `Documentation/DESIGN.md` before editing:
  - Preserve the approved 5-group sidebar (**Monitor**, **Discord**, **Services**, **Media**, **System** + **Preferences** footer), the **Automations** hub tabs, and the Aurora appearance.
  - Locate the relevant feature module (`js/views/`) or shared component (`js/components/`) first; reuse `SwiftBotStore` (`js/state.js`), `SwiftBotAPI` (`js/api.js`; the page's `postJSON` delegates to it, and `requestErrorBody`/`requestErrorText` read a failed request), the channel/role picker (`js/components/discord-picker.js`, via `data-channel-picker`/`data-role-picker`), `SwiftBotLifecycle` (`js/lifecycle.js`), `js/status.js`, `js/utils.js` (`escapeHTML`, `saveSwitch`, `switchRow`, `readNotice`, `readWithNotice`, `bindChoiceKeys`, `bindRadioChoices`), `js/components/dialogs.js` (`confirmDestructive`, `confirmDialog`, `commitEditor`, `bindEditorDelete`, `editorFeedback`, `editorValidity`, `bindActionPopover`, `trapFocus`) and `css/design-system.css`. Feature layout stays in the feature's existing stylesheet (`css/components.css`, `css/expressions.css`); `css/refinements.css` is historical and must not grow.
  - Route through `selectView`, including `#automations/all`. Keep Analytics and Rewind reads in their existing view scripts. Separate editor writes from refreshes. Retry only the read after acceptance. Cover workflow changes in `Tools/AdminPreview/regression/workflows.test.cjs`.
  - Announcer, Patchy, Welcome Flow, Lookup, Recordings and Game Tracker own their data, reads and editors in `js/views/{announcer,patchy,welcome,wikibridge,recordings,gametracker}.js`. Reuse `.ac-choice-row` and `.ac-tint-choice` for editor colours with a named radio group and `bindRadioChoices`. Verify one tab stop, a visible focus ring and draft retention. A successful `readWithNotice` already calls its render callback. Keep deferred work in `SwiftBotLifecycle` and capture the initiating control before awaiting a request.
  - The Recordings view owns the player shared by admin and member clips. Keep its release path in `SwiftBotLifecycle`. Check playback after navigating away and back. Use `commitEditor` for Game Tracker style and player saves. Exercise refused writes against the fixture.
  - The five admin sheets have zero `!important` declarations. Check `.hidden` in every layout you change. Use `:not(.hidden)` when an ID-scoped display would reveal hidden content. Use the system `prefers-reduced-motion` media query for CSS and `prefersReducedMotion()` for scripts. Keep this out of account preferences. Verify switch geometry as well as motion.
  - Route all first-party requests through `SwiftBotAPI`. Use `getJSON` and `postJSON` for JSON, `request` for a raw Response. Only `js/api.js` calls `fetch`. Set `timeoutMs` on bounded JSON reads to release the deadline when the body settles. Keep session expiry in `js/views/auth.js` and never replace `window.fetch` or automatically retry writes.
  - Reuse `editorRow`, `editorSection` and `editorToggle` in `js/components/dialogs.js`. Escape interpolated data before passing trusted markup. Check the gallery, Lookup and Announcer on both sides of 640px. Use `saveSwitch` for reversible switches.
  - `npm test` includes the Overview performance check. Load media on demand through `ensureMediaLibrary` when the palette or Recordings first needs it. Keep cold startup within 12 API reads and 30 scripts, without duplicate reads, surviving Overview timers or positive median growth in DOM nodes or listeners on repeated Commands visits. Document the user need and before/after measurements for any proposed change to these limits.
  - **Page layout anatomy (no drift):** Follow the 6-region page composition in `css/design-system.css` (`--page-header-height: 44px`, `--page-region-gap: 16px`): (1) Page Header (`.section-sticky` → `.section-sticky-row`, scrolls with the page, `36×36px` feature icon, `h1.section-mini-title` at `21px` (`19px` ≤ 880px), optional `.scope-pill`, page-level `.section-actions` only—never put `.search-field` in the header), (2) optional `.page-toolbar`, (3) optional `.ub-status` / `.page-summary`, (4) optional `.page-filters` / `.page-filters-stack` (search, sort, sub-tabs, `.filter-chip`), (5) Main Content with uniform `13px` muted `.ub-group-head h2` (`Title · Count`), and (6) optional drawers/dialogs/footer actions. Never add empty placeholder regions.
  - **Design system discipline (no drift):** `Resources/admin/css/design-system.css` is the single authoritative source for tokens (`--control-height`, `--control-compact`, `--control-radius`, `--panel-radius`, `--ub-*`, `--status-*`, `--danger-*`, `--focus-color`) and shared primitives (`.primary-action`, `.secondary-action`, `.tertiary-action`, `.mini-btn`, `.icon-btn`, `.is-destructive`, `.field-input`, `.field-select`, `.search-field`, `.segmented`, `.tab-strip`, `.filter-chip`, `.badge`, `.op-status-badge`, `.inline-result`, `.action-popover`, `.data-table`, `.ub-item`, `.ub-empty`, `.page-section`, `.visually-hidden`, `[data-tooltip]`). Accent-coloured text uses `var(--accent-ink)`, never raw `var(--accent)`; status colours use `--status-*`, never hex. Interface glyphs are Lucide only, never text characters such as `☰ ↑ ↓ × →`. Reuse these classes directly—do not invent page-specific buttons, segmented controls, filter chips, pills, or `#appShell input`/`#appShell select` overrides in feature stylesheets. Inspect changes in the dev-only component gallery (`/components` on `Tools/AdminPreview/server.js`, never exposed in production).
  - Keep one controller per feature. Rules and simulation belong in `js/views/automations-hub.js`, Commands in `commands.js`, Settings in `settings.js` and Sweep in `sweep.js`. Use the shell's `viewRoutes` for entry and rendering. Re-selecting a view does not restart lifecycle hooks. Use `SwiftBotLifecycle.setViewInterval` for polling. Keep the linked scripts and `AdminWebCopyTests` bundle list in sync. Run `shell.test.cjs` for route, timer and save recovery checks.
  - Keep Overview, sign-in and the member portal in `js/views/overview.js`, `auth.js` and `member.js`. Use `showSurface` for switching between admin, member and sign-in. Keep the previous surface usable on a refused sign-out. Use `confirmDialog` before removing a passkey. Member reads share `readMemberPage` and member Clips reuse `recordings.js`. Check `surfaces.test.cjs` in both engines, including delayed responses, Cancel, refusal and Retry. Use fixture accounts and synthetic passkeys only in these tests.
  - Respect state ownership (avoid adding new cross-feature globals), register view-scoped polling/timers with `SwiftBotLifecycle` so deactivation cleans them up, and follow the 6-state operational status taxonomy (`Healthy`, `Degraded`, `Failed`, `Disabled`, `Not configured`, `Unknown`).
  - Do not add stylesheets: the five in `Resources/admin/css/` are the complete set. Put new scripts/views under `Resources/admin/js/`, `js/components/`, or `js/views/`—do not grow monolithic inline `<style>` or `<script>` blocks in `index.html`, and do not add layout `style=` attributes or `!important`.
  - **No casual variants.** Do not introduce a new visual variant of an existing control (button, field, search, segmented, tab, chip, badge, switch, menu, row, dialog) without a documented justification: the user task that requires it, the peer it departs from, and a screenshot path, recorded in `Tools/AdminPreview/regression/exceptions.json` and `Documentation/WEBUI_DESIGN.md`. Use `match`, `task`, `peer`, `reason` and `evidence`. Include the same task, peer and screenshot path in the guide. Review the `webui-visual-review` PR artifact before approval. The drift guard (`npm run drift` in `Tools/AdminPreview/regression`, also part of `webui_unit_tests.mjs`) fails the change otherwise. Never edit or delete a guard or test to make a change pass.
  - Identify a peer page using the same layout before editing. Reuse the existing region and control classes. Document any exception with the user task that requires it. For shared changes, show the gallery and a peer route in light and dark at desktop and phone widths. Exercise real typing, keyboard focus, narrow layouts and any destructive flow with intercepted fixture requests. Include the relevant screenshot diff (`visual.cjs` + `compare.cjs`) and test results.
  - Never send a destructive request to a real SwiftBot while testing. Use `Tools/AdminPreview/server.js` and the regression fixture, which answers every non-GET request locally.
  - Verify with `node --test Tools/AdminPreview/webui_unit_tests.mjs`, `npm ci && npm test` in `Tools/AdminPreview/regression` (Chrome + WebKit browser suite), `Tools/AdminPreview/server.js` (desktop + mobile + Standby), and `AdminWebCopyTests` (which asserts `Bundle.main` resource packaging). `.github/workflows/webui.yml` runs the same guard and suites in CI. A source change alone does not resolve a UI issue: confirm the rendered result.
- If guidance in this file and `Documentation/AI_CONTEXT.md` ever appear to conflict, follow the repo reality and preserve existing behavior, then document the inconsistency in your final note.
