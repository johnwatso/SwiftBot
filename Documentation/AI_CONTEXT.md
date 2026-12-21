# SwiftBot — AI Agent Context
> **START HERE.** Read this file before making any changes to the SwiftBot codebase.
> This is the single authoritative reference for AI agents (Claude, Gemini, Kimi, Codex).
> See also: `ARCHITECTURE.md` (technical deep-dive), `AI_GUIDE.md` (common tasks & patterns), `ROADMAP.md` (live priorities + session log — **update as you work**).

---

## 1. Project Overview

SwiftBot is a **native macOS Discord bot manager** built entirely with Swift and SwiftUI.

| Property | Value |
|----------|-------|
| Platform | macOS 26+ |
| Language | Swift with Concurrency (async/await, actors) |
| Framework | SwiftUI — Apple-platform-first, no web frameworks |
| Design Language | Apple Human Interface Guidelines — Liquid Glass / modern macOS |
| Architecture | MVVM + actor isolation + EventBus pub/sub |
| Build System | Xcode + XcodeGen for the app, SwiftPM only for `Sources/UpdateEngine` |

**What it does:** Connects to Discord via WebSocket gateway, monitors server events, and executes automated rules when events match. Also supports AI replies, wiki lookups, update monitoring (Patchy), multi-node cluster failover (SwiftMesh), and a web-based admin UI.

**Philosophy:** Apple-platform-first. Native macOS only. No external UI frameworks. SwiftUI throughout. Visual rule builder inspired by Apple Shortcuts.

---

## 2. Core Architecture

### Event Pipeline

```
Discord Gateway WebSocket
    ↓
DiscordService.receiveLoop()
    ↓
DiscordService.handleGatewayPayload()
    ↓
AppModel.handlePayload()
    ├── handleMessageCreate()    → executeCommand() / rule evaluation
    ├── handleVoiceStateUpdate() → EventBus.publish(VoiceJoined/Left)
    ├── handleReady()
    └── handleGuildCreate()
    ↓
EventBus → Plugins (WeeklySummaryPlugin, etc.)
    ↓
AutomationService.dispatch(event)   (moderation first, then ordinary automations)
    ↓
Automations.Rule: WHEN trigger → IF conditions → THEN steps   (§9, AutomationStore)
    ↓
DiscordService.execute(action, for: event, context: &context)
    ├── Update PipelineContext (modifiers / AI)
    ├── sendMessage()
    └── Discord REST API calls (roles, moderation, etc.)
    ↓
Discord REST API (https://discord.com/api/v10)
```

### Block-Based Rule Pipeline

Rules execute in a strict linear sequence:

```
START
  ↓
[Trigger]      — What fires the rule (optional on new/unconfigured rules)
  ↓
[Filters]      — 0+ conditions: server, channel, user, duration, role
  ↓
[Modifiers]    — 0+ message modifiers: replyToTrigger, mentionUser, sendToDM, sendToChannel
  ↓
[Actions]      — 1+ outputs: sendMessage, addRole, kick, AI generation, etc.
  ↓
END
```

**Critical:** `rule.trigger == nil` and `rule.actions == []` are **valid, expected states** for new rules. Never pre-populate. Never assume a rule has content.

### PipelineContext

Mutable context threaded through execution. Modifiers set fields; Actions read them:

```swift
struct PipelineContext {
    var aiResponse: String?           // set by generateAIResponse block
    var targetChannelId: String?      // override by sendToChannel modifier
    var mentionUser: Bool = true      // set by mentionUser modifier
    var replyToTriggerMessage: Bool   // set by replyToTrigger modifier
    var mentionRole: String?          // set by mentionRole modifier
    var isDirectMessage: Bool         // set by sendToDM modifier
}
```

---

## 3. Key Services

| File | Purpose |
|------|---------|
| `AppModel.swift` | Primary app state `@MainActor ObservableObject`. Bot lifecycle, settings, gateway coordination, rule engine orchestration, Patchy scheduler, plugin management. |
| `AppModel+Commands.swift` | Slash command handlers |
| `AppModel+Gateway.swift` | Gateway event parsing and dispatch |
| `AppModel+AI.swift` | AI provider routing and response generation |
| `DiscordService.swift` | Discord WebSocket gateway + REST API actor. Rule action execution. AI replies. Wiki lookup. |
| `Sources/SwiftBot/Models/` | Directory containing modular data models: `Automations.swift` (rules), `BotSettings.swift` (config), `EventBus.swift` (pub/sub), `ClusterModels.swift` (mesh). |
| `ClusterCoordinator.swift` | SwiftMesh cluster: leader election, health monitoring, replication, failover |
| `Services/RecordingDirectoryClient.swift` / `AppModel+RecordingCoordination.swift` | WebUI pairing carries a local sharing choice into native confirmation, automatic website approval requests to Ruru, stable node routing and combined recordings; independent of Discord ownership. See `RECORDING_COORDINATION.md`. |
| `Persistence.swift` | ConfigStore, DiscordCacheStore, SwiftMeshConfigStore, MediaLibraryConfigStore, MeshCursorStore (actors). Rules live in `Services/AutomationStore.swift`. Keychain for secrets. |
| `AdminWebServer.swift` | Owns admin sessions, request policy and route dispatch. Group dependencies in `Services/AdminWebHandlers.swift`, assemble them in `AppModel+AdminWebHandlers.swift` and keep DTOs in `Models/AdminWebPayloads.swift`. |
| `Resources/admin/` | The admin WebUI and every feature page. `index.html` holds shell markup, bootstrap, routing, appearance and shared helpers. `js/views/` owns Overview, authentication, the member portal, the Automations hub and rule editor, Commands, Settings, Activity, Analytics, Rewind, Expressions, SwiftMesh, Preferences, Sweep, Announcer, Patchy, Welcome Flow, Lookup (`wikibridge.js`), Recordings and Game Tracker. Use `commitEditor` and `bindEditorDelete` for editor mutations. See `js/components/` for shared dialogs, row menus, palette, feature icons and the channel/role picker, `js/api.js` for shared requests (`SwiftBotAPI`, `requestErrorBody`) and `css/design-system.css` for tokens and shared primitives. The native app has no feature pages. Rules: `WEBUI_DESIGN.md`. |
| `Sources/UpdateEngine` | Local package linked by Xcode. Edit Patchy providers in `Sources/UpdateEngine/Sources/UpdateEngineCore`. Run both package and app tests. |

### Storage

| Data | Path |
|------|------|
| Settings (non-sensitive) | `~/Library/Application Support/SwiftBot/settings.json` |
| Rules | `~/Library/Application Support/SwiftBot/automations.json` |
| Automation checkpoints and memory | `automation-executions.json` and `automation-memory.json` in the same directory; both replicated by SwiftMesh |
| Discord metadata cache | `~/Library/Application Support/SwiftBot/discord-cache.json` |
| SwiftMesh config | `~/Library/Application Support/SwiftBot/swiftmesh-config.json` |
| Mesh replication cursors | `~/Library/Application Support/SwiftBot/mesh-cursors.json` |
| **Credentials** | Keep credentials in Keychain and scrub legacy configuration after verified storage. |

### Keychain Accounts

`ConfigStore` owns `discord-token`, the admin OAuth, local password and tunnel accounts, SwiftMiner pairing and per-provider game and team keys. `openai-api-key` is retired. `SwiftMeshConfigStore` owns `cluster-shared-secret`. Mesh enrollment and Ruru use `swiftmesh-credential-enrollment` and `swiftbot.mesh.witness`. Admin sessions, signing and passkeys use the `swiftbot.admin.web.` namespace.

Use throwing reads for configuration. Only a missing item means absence. Stop startup on unreadable settings or an inaccessible credential, repair access and restart. Keep legacy data until the destination is verified. XCTest uses the in-memory Keychain backend.

Automation webhook URLs (which usually embed the webhook's token) are `"automation-webhook.<credential ID>"`, owned by `AutomationWebhookVault` in `AutomationStore.swift`. Rules everywhere else (memory, `automations.json`, the execution journal, mesh snapshots, the WebUI) carry only `Step.webhookCredentialId`. The WebUI field is write-only: blank keeps the saved URL. Standbys pull the URLs through `MeshCredentialsResponse.automationWebhookURLs`.

---

## 4. SwiftMesh Cluster Rules

### Discord Output Gate — STRICTLY ENFORCED

| Node Mode | May Send Discord Messages |
|-----------|--------------------------|
| **Standalone** | ✅ YES |
| **Leader (Primary)** | ✅ YES |
| **Standby** | ❌ NO — monitoring only, may promote |
| **Worker** | ❌ NO — processing only, never sends |

**Keep Discord writes behind the output gate.** Carry the original `DiscordWritePermit` across suspension points and check its generation and deadline immediately before sending, including automation webhooks.

### Cluster Safety Rules

- **Term validation:** Stale leader notifications, worker registry and conversation sync return HTTP 409. Keep authorization failures separate.
- **Monotonic cursors:** Replication cursors only advance forward. Never regress.
- **Startup ownership:** Restore the checkpoint before accepting leadership. Ruru arbitrates managed ownership. The configured role and peer status alone cannot guarantee exclusivity. See [recovery](SWIFTMESH_RELIABILITY.md).
- **Auth is fail-closed:** All non-`/health` mesh routes require valid HMAC when `sharedSecret` is set.
- **Cursor keying:** Use stable `nodeName`, NOT endpoint URL. URL changes during failover must not orphan replication state.
- **Promotion side-effects:** `promoteToLeader()` preserves `replicationCursors` and advances their term so promotion does not force a full replay.
- **Standby must run HTTP server:** Standby nodes must have their HTTP server active to receive sync pushes.

### WebUI-era recovery (2026-10-05)

- Runtime ownership, rather than the configured role, gates bot output and shared writes. Ordinary settings saves preserve the elected role.
- Each Mac owns its WebUI address and tunnel. Shared configuration uses an allowlist; Cloudflare credentials, companion apps, sessions, and passkeys remain local.
- Managed nodes serve a small standby homepage instead of the admin dashboard. Runtime ownership controls this page and automatic browser refresh across takeover/demotion; the HTTP listener, mesh sync and opted-in recording reads stay running. Browser writes retain their server-side ownership guard.
- Credential fetches require an approved node's Ed25519 signature as well as mesh authentication. Replicated approvals contain only public verification keys; private signing keys remain in Keychain and their own Join Codes.
- Credential endpoints require a node enrollment proof in addition to mesh HMAC. Treat a Failover Join Code as a secret.
- Handback freezes/drains the current owner, catches up state, then closes the old owner before promotion. Ruru is required for new SwiftMesh deployments and expires output with a monotonic deadline; existing peer-only pairs are legacy-compatible but not partition-safe.
- With Ruru, only a refused renewal (`MeshOwnershipRenewal.lost`) or a passed local deadline demotes; an unanswered renewal is retried. A witness-backed configured or preferred Primary with no leader to watch keeps acquiring (`startOwnershipRecoveryIfNeeded`). A Standby whose Ruru fingerprint (`MeshNodeHealth.ownershipWitness`) differs from the owner's never promotes or hands back.
- SwiftBot may report bounded configuration, credential, snapshot, peer-sync and Discord readiness to a capable Ruru. This operational status is diagnostic only; it is never an ownership or promotion input.
- Automation checkpoints hold ambiguous actions for review; compute jobs use durable IDs and outbound polling. No exactly-once Discord or lossless Gateway claim.
- See `SWIFTMESH_RELIABILITY.md` for setup, protocol boundaries, and rollout limits.

### Mesh Phases (All Complete ✅)
Phase 1: failover + term safety · Phase 2: conversation sync + pagination + cursors · Phase 2.1: nodeName cursor keying · Phase 3: wiki cache replication

---

## 5. UI Design Rules

Read `Documentation/DESIGN.md` before making UI changes. The native console Overview is the user-approved visual baseline (2026-12-15). Use its shared headers, section spacing and standalone service cards. Keep each settings heading above one grouped surface. Older SwiftMesh density examples are historical.

All UI in SwiftBot **must** follow:

1. **Apple Human Interface Guidelines** — always, without exception
2. **SwiftUI only** — no AppKit views unless unavoidable (use `NSViewRepresentable`)
3. **System Settings layout style** — sidebar navigation, split-pane layouts where appropriate, material backgrounds
4. **Liquid Glass / modern macOS design language** — `.ultraThinMaterial`, `.thinMaterial`, semantic system colors
5. **Native console patterns** — no CSS-like layouts or custom scrollbars. Overview’s service cards are approved; reuse them rather than introducing unrelated decorative grids.
6. **No external UI frameworks** — zero SwiftPM UI dependencies

**Typography:** System fonts only (`.headline`, `.subheadline`, `.caption`, `.title2`, `.title3`)
**Color:** Semantic system colors (`.primary`, `.secondary`, `.accentColor`) — avoid hard-coded hex
**Console spacing:** Match Overview: 36pt page gutters, 32pt top / 40pt bottom insets, 24–32pt between major sections, and a 1120pt maximum content width. Retain denser metrics inside diagnostic controls where useful.

### Admin WebUI (`Resources/admin/`)

The WebUI is in [maintenance mode](WEBUI_DESIGN.md#11-enforcement--change-workflow). Tie refactoring to a concrete issue or requested feature and keep the existing regression checks in place.

The rules above are for native SwiftUI. The WebUI is vanilla HTML, CSS and JavaScript with its own reference, `Documentation/WEBUI_DESIGN.md`; read it before any WebUI change. In short:

- Preserve Aurora, the five sidebar groups plus the Preferences footer, and the Automations hub tabs. No frontend framework, build step, new stylesheet or catch-all override file.
- Name a peer page with the same layout archetype and reuse its regions and controls. Shared values and primitives live only in `css/design-system.css`; shared behaviour in `js/utils.js` (`switchRow`, `readNotice`, `readWithNotice`, `bindChoiceKeys`, `bindRadioChoices`) and `js/components/dialogs.js` (`confirmDestructive`, `confirmDialog`, `bindActionPopover`, `trapFocus`, `editorRow`, `editorSection`, `editorToggle`). Escape user input before inserting it in a trusted editor template.
- `js/api.js` owns the only first-party `fetch` call. Prefer `SwiftBotAPI.getJSON` and the CSRF-aware page `postJSON`. Use `timeoutMs` on bounded JSON reads and `SwiftBotAPI.request` for raw responses. `auth.js` registers a new expiry callback per session. Only a matching session’s same-origin `/api/` 401 with error `unauthorized` triggers it. Keep reauthentication prompts and login failures local.
- `js/utils.js` coordinates `setMessage` and `showSaveStatus` so only one bottom notice appears. Keep recoverable read failures beside their data with `readWithNotice`. A refused write must leave a usable control and require an explicit retry.
- `js/views/recordings.js` owns media access, player controls, suggestions, the admin library and member clips. `SwiftBotLifecycle` releases the active player on departure. Retain the selected item independently of the mounted player. Commit filters only with successful library reads. The command palette and Recordings use `ensureMediaLibrary` to share the first read on demand. Check native export readiness on Recordings entry. A media probe must respect the owner’s full HLS duration. Use `streaming.test.cjs` and `RecordingReliabilityTests` for playback and native export changes. `js/views/gametracker.js` owns player settings, provider connections, rank history and post style. The Discord message renderer stays shared with Lookup.
- The five admin stylesheets rely on the cascade for visibility and reduced motion. Check `visibility.test.cjs` after changing display, transitions, or the dialog switches. The Node suite rejects `!important` declarations.
- `viewRoutes` in `index.html` maps each sidebar or hub destination to its title, page and entry or render function. Keep one route per destination. The All tab shares Automations. Repeated selection runs the route again without restarting lifecycle timers. Register polling with `SwiftBotLifecycle.setViewInterval` and leave via `transitionTo(null)` on sign-out. Keep the live Overview details and recent activity even when retiring old routes. Ignore legacy dashboard layout records.
- Use `js/utils.js` for `escapeHTML` and `saveSwitch`. Settings and Commands share editor submission through `commitEditor`. Test refusal, draft recovery and refresh-only Retry in `shell.test.cjs`.
- `js/views/overview.js` owns live health, activity filters, voice, weekly highlights and polling. Keep the effective health severity when updating the freshness clock. Label a weekly result as cached only when an earlier snapshot exists.
- `js/views/auth.js` owns sign-in, sign-out, expiry, passkeys and `showSurface`. Apply the shell transition only on a confirmed logout or session expiry. Confirm removal against the named passkey. Keep the server’s authentication and role decisions authoritative.
- `js/views/member.js` owns the launcher and Replay selection. Use `readMemberPage` and the shared `SwiftBotStore` request token so a late failure cannot replace the new page after Back or sign-out. Reuse Replay rendering from `rewind.js` and Clips from `recordings.js`. Run `surfaces.test.cjs` after changes.
- Keep the Commands master switch mounted while searching or navigating so a pending save keeps its owner. `performance.cjs` runs in `npm test` and checks the startup and navigation limits in `WEBUI_DESIGN.md` §11. Bootstrap shares the first Overview and Announcer reads with navigation. Recompute Overview alerts from the settled Patchy and Sweep data. Overview and Analytics request their own usage data on entry. Let `readWithNotice` handle successful renders and register delayed refreshes with `SwiftBotLifecycle`.
- Bulk and destructive actions confirm the exact selection (server, count, items, effect) with Cancel focused, and never act on hidden or out-of-scope items.
- A new visual variant of an existing control needs a documented justification in `Tools/AdminPreview/regression/exceptions.json`; record the exact match, user task, peer, reason and screenshot. Repeat the task, peer and screenshot path in `WEBUI_DESIGN.md`. Check the PR’s `webui-visual-review` artifact before approval. Use adaptive status tokens for text and stable `--status-*-fill` for decorative fills.
- Accent text uses `--accent-ink`, status colours `--status-*`, icons Lucide only. A control's visible text is its accessible name. Scripted motion (scrolling and timed advance) follows `prefersReducedMotion()`. It reads the same system media query as CSS. The WebUI no longer stores a motion override.
- Verify rendered behaviour, not just source: `node --test Tools/AdminPreview/webui_unit_tests.mjs`, `npm test` in `Tools/AdminPreview/regression` (Chrome and WebKit against an intercepted local fixture), and `AdminWebCopyTests`; CI runs the same checks (`.github/workflows/webui.yml`). Never point the preview or tests at a real SwiftBot.

---

## 6. Rule Builder System

Rules are edited in the WebUI's automation editor (`openAutomationEditor` in
`Resources/admin/js/views/automations-hub.js`): name, WHEN trigger, IF filters, THEN steps,
variable chips filtered by trigger (`automationVariables`, mirroring
`Automations.Variable.appliesTo`), Check (`/api/automations/validate`) and
Simulate (`/api/automations/simulate`, `AutomationService.simulate`).

### Validations & Custom Inputs

- **Validation:** Save/Create button is gated by rule name non-emptiness and presence of at least 1 action step (`rule.steps.isEmpty == false`).
- **Variables:** message, log and webhook fields offer insertable chips for the context tokens the trigger supports (e.g. `{username}`, `{channelName}`).
- **Live dispatch:** every live source (messages, voice, members, media, reactions, automation slash commands) goes through `AutomationService.dispatch`, which runs moderation first and skips ordinary automations after a destructive moderation step. A run returns at its first pending delay and continues in its own task, so the Gateway receive loop is never held for a wait.
- **Reactions and slash commands:** `MESSAGE_REACTION_ADD` becomes a `reactionAdded` event (`AppModel.automationReactionEvent`). Enabled `slashCommand` rules are registered as guild commands unless a built-in or Lookup command owns the name, and are acknowledged privately before they run (`handleAutomationSlash`).

---

## 7. Development Constraints

### Always Do

- ✅ Swift Concurrency (`async/await`, `actor`, `@MainActor`, `Task`)
- ✅ Keychain for ALL secrets — never write to disk
- ✅ Treat `project.yml` as the source of truth for app project settings
- ✅ Run `xcodegen` after editing `project.yml`
- ✅ `.id(selectionID)` on all list-detail views to prevent SwiftUI state leakage
- ✅ Look up current selection INSIDE binding closures — never capture IDs at creation time
- ✅ `await MainActor.run {}` when updating `@Published` from background actors
- ✅ Use `embedJSON` from UpdateEngine directly for Patchy Discord notifications
- ✅ Persist Discord metadata cache on disconnect (offline config editing must work)

### Never Do

- ❌ Pre-populate new rules with default trigger or actions
- Keep shared types under `Models/`. The main actor owns the observable `MediaActivity` counters and export jobs.
- ❌ Add new SwiftPM dependencies without explicit justification
- ❌ Convert the main app target into a Swift package or add a repo-root `Package.swift`
- ❌ Break existing UI layouts or split-pane behaviors
- ❌ Send Discord output from Standby or Worker nodes
- ❌ Use `#if DEBUG` to gate production logic
- ❌ Call `test*` methods from production code paths
- ❌ Key mesh cursors by endpoint URL (use `nodeName`)
- ❌ Bypass `DiscordService.outputAllowed` gate
- ❌ Manually reconstruct Patchy Discord embeds

---

## 8. Agent Coordination

If multiple agents are working in parallel, coordinate before editing the same files and prefer clear ownership by area for the duration of the task.

This file does not assign permanent file owners. Treat any historical ownership notes elsewhere as advisory, not authoritative.

---

## 9. Data Types Quick Reference

### Automations.Rule
```swift
struct Rule: Codable, Identifiable, Hashable, Sendable, Validatable {
    var id: String
    var name: String
    var enabled: Bool
    var category: Category
    var trigger: Trigger
    var filterLogic: FilterLogic
    var filters: [Filter]
    var steps: [Step]
}
```

### TriggerKind
`userJoinedVoice` · `userLeftVoice` · `userMovedVoice` · `messageCreated` · `memberJoined` · `memberLeft` · `reactionAdded` · `slashCommand` · `mediaAdded` · `schedule` · `scheduledEvent`

### FilterKind
- **Scope:** `inChannel`, `directMessage`
- **User:** `userIsOneOf`, `userHasAnyRole`, `userHasAllRoles`, `userHasNoneOfRoles`
- **Message Content:** `messageContains`, `messageContainsAny`, `messageEquals`, `messageDoesNotContain`, `messageMatchesRegex`, `messageIsReply`
- **Author:** `fromBot`
- **Voice:** `minVoiceDurationSeconds`
- **Reaction:** `reactionEmoji`
- **Media:** `mediaSource`
- **Memory:** `counterAtLeast`, `counterBelow`

### StepKind
`sendMessage` · `modifyMember` · `modifyMessage` · `log` · `webhook` · `delay` · `aiTransform` · `branch` · `otherwise` · `endBranch` · `incrementCounter` · `resetCounter`

The active pipeline is `Automations.Rule` → `AutomationService`, edited in the
WebUI. See the event pipeline in §2. Conditions support nested flat-ID groups using all/any/none; If/Otherwise
steps may nest and persist their selected branch across delayed recovery. Named
counters expire per occurrence and can be shared across rules by user/channel/guild
scope, or isolated to one rule. Cooldowns, counter effects and schedule cursors
persist in `automation-memory.json`; corrupt memory blocks execution.

`AppModel+Automations` polls schedules every 15 seconds on the output owner.
One-time, daily, weekly and interval schedules are supported; calendar repeats use
an IANA time zone. Events is an admin-only WebUI page populated from Discord's
Scheduled Events REST endpoint. Announcements are one-off and support event start, signed offsets,
or an absolute custom time. The Events list uses a trash button to cancel/remove an
announcement, with no enable toggle in its editor. Moving an already admitted
event never creates another run for the same announcement. The latest occurrence catches up within five minutes;
older occurrences are skipped. Event state is refreshed before external effects.
Disabled, deleted or edited scheduled workflows stop before sending, and cancelled,
removed, rescheduled or unverifiable Discord events stop with a diagnostic. Actual
sends still use the existing ownership and output guards. In-flight effects with
unknown outcomes require review; recovery does not promise exactly-once delivery.

Simulate uses an isolated copy of live counters/cooldowns and fake output
providers, reports selected/skipped steps, and skips real delays. Recent runs show
saved step traces, errors, waits and recovery review state. Failure policy can
continue or stop subsequent steps. All new rule fields are optional for old data.
Embedded message text resolves variables and validates Discord limits before send.
Event tokens: `{eventName}` `{eventDescription}` `{eventURL}` `{eventStart}`.

### MemberOp (7 cases)
`addRole` · `removeRole` · `timeout` · `removeTimeout` · `kick` · `ban` · `moveVoice`

Ban uses `kickReason` (shared with kick) and optional `banDeleteMessageSeconds`
(0–604800, default 0 preserves history). Timeout duration is 1–2419200 seconds;
use `removeTimeout` to clear it explicitly. Kick/ban reasons support variables
and reach Discord's audit log. Moderation's admin-only WebUI shows recent
success/failure audit entries, searchable rules, and enforcement summaries.

### MessageOp (2 cases)
`delete` · `react`

### Automations.Variable (12 tokens)
`{username}` `{userId}` `{userMention}` `{channelName}` `{channelId}` `{guildName}` `{guildId}` `{message}` `{messageId}` `{duration}` `{mediaFile}` `{mediaSource}`

---

## 10. Before Marking Any Task Complete

- [ ] Build succeeds — 0 errors, 0 new warnings
- [ ] Modified feature works as expected
- [ ] No regressions in unrelated features
- [ ] If the WebUI changed, the contract tests, drift guard and browser regression suite pass, and shared changes have before/after screenshots in Light and Dark at desktop and phone widths (`WEBUI_DESIGN.md` §11)
- [ ] If `project.yml` changed, regenerate with `xcodegen`
- [ ] If versioning or release metadata changed, verify `project.yml`, `SwiftBot.xcodeproj/project.pbxproj`, and the ShipHook stable feed in `docs/appcast.xml` stay aligned
- [ ] **Update `ROADMAP.md`** — tick off any item this work closed, strike items that became invalid, and add a one-line entry under the session log with the commit hash(es) and key decisions. Don't let the roadmap drift out of sync with the codebase.

---

*Last updated: 2026-12-14*
*See `ARCHITECTURE.md` for full technical detail · `AI_GUIDE.md` for common task recipes*
