# AI Assistant Quick Reference

This file provides quick answers to common questions and tasks for AI assistants working on this codebase.

## Quick Facts

- **Platform:** macOS app (SwiftUI)
- **Main State:** `AppModel` in `AppModel.swift`
- **UI:** `RootView.swift` contains all views
- **Models:** Split between `Models.swift` (system) and `RootView.swift` (UI-specific)
- **Discord API:** `DiscordService.swift` (actor)
- **Storage:** JSON files in `~/Library/Application Support/SwiftBot/`
- **Mesh Cursor Durability:** `mesh-cursors.json` via `MeshCursorStore`
- **Patchy Monitor:** SourceTarget-based monitoring UI + hourly runtime scheduler in `AppModel.swift`
- **UpdateEngine Module:** Swift package in `Sources/UpdateEngine`, used by Patchy runtime for source fetch/check logic
- **SwiftMesh State:** Fully implemented through Phase 3 (failover, conversation replication, wiki-cache sync)

## UpdateEngine + Patchy Runtime

- **Purpose:** Standalone update detection infrastructure that is vendor-agnostic and reusable across future sources (GPU vendors, Steam, and other feeds).
- **Status:** Integrated into SwiftBot runtime for Patchy monitoring and delivery, while keeping core UpdateEngine abstractions reusable and isolated.
- **Current core abstractions:**
  - `UpdateSource` protocol (`sourceKey`, `fetchLatest()`)
  - `UpdateItem` protocol (`sourceKey`, `identifier`, `version`)
  - `VersionStore` protocol with async `JSONVersionStore` and `InMemoryVersionStore`
  - `UpdateChecker` actor + `CacheKeyBuilder` for identifier-based checks and scoped keys (global or per-guild)
- **Built-in standalone sources:**
  - `NVIDIAUpdateSource`
  - `AMDUpdateSource` (summary prioritizes Highlights, then Fixed Issues, then first meaningful paragraph)
  - `IntelUpdateSource` (identifier = Intel version, cache key `intel-default`)
  - `SteamNewsUpdateSource`
- **Current integration path:**
  1. `AppModel` Patchy scheduler checks configured SourceTargets hourly.
  2. Runtime groups targets by source, fetches once per group, then fan-outs delivery.
  3. Discord send path uses UpdateEngine embed JSON directly (fallback text only if embed is missing/invalid).

## AI Reply Pipeline (Naturalness & Memory)

- **Centralized Logic:** `PromptComposer` in `Models.swift` is the single source of truth for shaping AI responses.
- **Message Formatting:**
  - **Speaker Attribution:** All user turns are formatted as `Name: content` to help the AI track multi-user history.
  - **Trimming:** Assistant messages are capped at 300 characters in the transcript to prevent tone poisoning and token bloat.
  - **History Window:** 8-turn sliding window provides consistent short-term memory.

- **Analytics Context Enrichment (Proposed Feature 5):**
  - **Fact Extraction:** Injects `lastSeenDuration` (e.g., "14 days ago") and `firstSeenStatus` ("first time this week") into the system prompt.
  - **Tone Bias:** The system prompt will be dynamically adjusted based on analytics predicates (e.g., "If this is the user’s first join after 10 days, use a witty/sarcastic welcome tone").

- **Grounded System Prompt:** 
  - Automatically injects current **Server Name**, **Channel Name**, and **Local Time**.
  - Merges recent **Wiki Context** if available from the `!finals` command cache.
- **Fallbacks:** Prefers `AppleIntelligenceEngine` (native) but falls back to `OllamaEngine` (local API) with an identical prompt payload.

## SwiftMesh (High Availability)

> **Note:** Worker mode is temporarily disabled in the UI for UX redesign. Primary and Fail Over modes remain fully functional.

- **Architecture:** Monotonic term-based leader election with standby nodes.
- **Persistence:** Cursors are keyed by stable `nodeName` and saved to `mesh-cursors.json`.
- **Sync Protocol:**
  - Incremental `MemoryRecord` push from Leader to Standby/Worker.
  - Heartbeat-based health monitoring (10s poll, 3-miss promotion threshold).
  - Split-brain protection via `leaderTerm` validation on all mesh routes.
  - Gap detection via `fromCursorRecordID` in `MeshSyncPayload` — mismatch triggers resync via `POST /v1/mesh/sync/conversations/resync`.
  - Paginated resync (`hasMore: Bool`) — standby requests next page immediately until caught up.
  - Wiki cache sync (Phase 3) — standbys pull `WikiContextEntry` batches from leader via `GET /v1/mesh/sync/wiki-cache`.
- **Promotion side-effects:** `promoteToLeader()` clears all replication cursors and fires `onCursorsChanged([:])`.

### Current Mesh Networking Contract (As Implemented 2026-03-07)

- **Internet peers are allowed:** peer hosts are no longer limited to private LAN ranges.
- **Unsafe targets are still blocked:** wildcard and metadata endpoints are rejected (`0.0.0.0`, `::`, `169.254.169.254`, `metadata.google.internal`).
- **Port normalization rule:** if a peer URL omits a port, SwiftMesh defaults it to the node's configured mesh port (`clusterListenPort`, default `38787`).
- **No implicit 80/443 fallback for mesh peers:** missing ports normalize to the mesh port.
- **Explicit peer ports are allowed:** if a port is provided, it is preserved.
- **Auth rule remains strict:** all non-`/health` mesh routes require valid HMAC when `sharedSecret` is configured. In non-standalone mode with empty secret, requests fail closed (`401`).
- **Startup split-brain reconciliation:** a node configured as leader probes configured leader `/cluster/status` and starts in standby if an active remote leader is found.
- **Registration callback hardening:** leader stores worker/standby callback URL using observed remote source host + declared listen port (fallback to advertised baseURL).

## Common Tasks

### SwiftMesh Status Checklist

When asked for current SwiftMesh status, use this baseline:
- **Phase 1 (done):** standby failover, leader-term safety, leader-change propagation.
- **Phase 2 (done):** conversation incremental sync, gap-resync, pagination, durable cursors.
- **Phase 2.1 (done):** cursor keying hardened to stable `nodeName` (not endpoint URL).
- **Phase 3 (done):** wiki cache/state replication via `GET /v1/mesh/sync/wiki-cache`.
- **All planned SwiftMesh phases shipped.**

### Adding a New Command

**Location:** `AppModel.swift` → `executeCommand()` method

```swift
// Add case to switch statement around line 260
case "mycommand":
    // Process arguments from tokens array
    let arg = tokens.count > 1 ? tokens[1] : ""
    return await send(channelId, "Response: \(arg)")
```

**Don't forget:** Update help text in the "help" command case.

### Adding a New Event Type

**Location:** `Models.swift` → EventBus System section

```swift
// Add after MessageReceived struct
struct MyNewEvent: Event {
    let someData: String
    // ... other properties
    
    init(someData: String) {
        self.someData = someData
    }
}
```

**Then:** Publish it somewhere in `AppModel.swift` or `DiscordService.swift`:
```swift
await eventBus.publish(MyNewEvent(someData: "value"))
```

### Creating a New Plugin

**Location:** `Models.swift` → after `WeeklySummaryPlugin`

```swift
final class MyNewPlugin: BotPlugin {
    let name = "MyPlugin"
    private var tokens: [SubscriptionToken] = []
    
    init() {}
    
    func register(on bus: EventBus) async {
        let token = await bus.subscribe(MessageReceived.self) { [weak self] event in
            // Handle event
        }
        tokens.append(token)
    }
    
    func unregister(from bus: EventBus) async {
        for token in tokens {
            await bus.unsubscribe(token)
        }
        tokens.removeAll()
    }
}
```

**Register it:** In `AppModel.init()`, add:
```swift
let myPlugin = MyNewPlugin()
Task { await pluginManager.add(myPlugin) }
```

### Adding a Setting to BotSettings

**Location:** `Models.swift` → `BotSettings` struct

```swift
struct BotSettings: Codable, Hashable {
    // ... existing properties
    var myNewSetting: Bool = false
}
```

**Add UI:** In `RootView.swift` → `SettingsView`, add control:
```swift
Toggle("My New Setting", isOn: $app.settings.myNewSetting)
```

### Patchy SourceTarget Editing

- **View:** `PatchyView.swift`
- **Runtime orchestration:** `AppModel.swift`
- **Key runtime methods:**
  - `addPatchyTarget(_:)`
  - `updatePatchyTarget(_:)`
  - `togglePatchyTargetEnabled(_:)`
  - `runPatchyManualCheck()`
  - `sendPatchyTest(targetID:)`
  - `sendPatchyNotificationDetailed(...)`

### Adding a New View Tab

**Location:** `RootView.swift` → `RootView` body

```swift
// Add after existing tabs
.tabItem {
    Label("My Tab", systemImage: "star.fill")
}
MyNewTabView()
    .environmentObject(app)
```

**Create view struct:** In `RootView.swift`, add:
```swift
struct MyNewTabView: View {
    @EnvironmentObject var app: AppModel
    
    var body: some View {
        VStack {
            Text("My Tab Content")
        }
        .padding()
    }
}
```

### Adding a Gateway Event Handler

**Location:** `AppModel.swift` → `handlePayload()` method

```swift
case "MY_EVENT_NAME":
    handleMyEvent(payload.d)
```

**Then create handler:**
```swift
private func handleMyEvent(_ raw: DiscordJSON?) {
    guard case let .object(map)? = raw else { return }
    // Parse and handle event
}
```

### Adding a Rule Trigger Type

**Location:** `Sources/SwiftBot/Models/Automations.swift` → `TriggerKind` enum

```swift
enum TriggerKind: String, Codable, Hashable, Sendable, CaseIterable {
    // ... existing cases
    case myNewTrigger
}
```

**Then:**
1. Update `TriggerKind.visibleCases(for:)` if the trigger should only appear under specific categories (e.g. automation vs moderation).
2. Define UI labels in `AutomationsView.swift` inside the `AutomationLabels.trigger(_:)` helper.
3. Add corresponding icons and colors inside `ruleSymbol(_:)` and `ruleTint(_:)` in `AutomationsView.swift`.
4. Fire evaluations in the event handlers of `AppModel` or `DiscordService` by routing the matching event to the rule engine.

### Adding a Rule Action Type (Step Kind)

**Location:** `Sources/SwiftBot/Models/Automations.swift` → `StepKind` enum

```swift
enum StepKind: String, Codable, Hashable, Sendable, CaseIterable {
    // ... existing cases
    case myAction
}
```

**Then:**
1. Define any new parameter fields needed for the step in the `Automations.Step` struct in `Automations.swift`.
2. Add the action as a preset inside `stepPresets(for:)` in `AutomationRuleEditor.swift` to make it selectable.
3. Build the UI form controls for your step configuration inside `stepFields(index:)` in `AutomationRuleEditor.swift`.
4. Register its label inside `AutomationLabels.stepKind(_:)` in `AutomationsView.swift`.
5. Implement the execution logic inside `DiscordService.swift`'s async execution loop.

## Coding Standards & Safety (March 2026)

To ensure production stability and maintainable test coverage, follow these rules:

- **❌ No `test*` calls from production code:** Methods prefixed with `test` (e.g., `testIsSSRFSafeHost`) are for diagnostic or unit test use only. Never call them from the main app runtime flow.
- **❌ No release logic inside `#if DEBUG`:** Logic required for the production application to function must not be gated by `#if DEBUG`. If you need to override values for testing, use `TaskLocal`, environment variables, or dedicated test-only extensions in a separate file.
- **✅ Test Helpers Location:** All automated test helpers and unit-test-only code should be located in the `Tests/SwiftBotTests` target or in files explicitly excluded from the production build.
- **✅ Diagnostic Features:** User-initiated diagnostic features (like "Test Connection" in the UI) are production features. Name them accordingly (e.g., `runTestConnection()`, `performHealthProbe()`) to distinguish them from unit test helpers.
- **✅ 100% Swift Native Architecture:** Keep the application fully native. Avoid introducing web technologies, heavy cross-platform abstractions, or non-native UI patterns. Use SwiftUI and standard Apple frameworks. Leverage pre-existing Swift projects and native technologies where possible.
- **✅ Guard Against Feature Drift (Modular/Integration Policy):** If a feature starts to drift too far from the original design and core responsibilities of SwiftBot (a native Discord bot manager), avoid cluttering the core app. Look at moving the feature to its own standalone app or package, and integrate it into SwiftBot via clean integration points/APIs (similar to how `SwiftMiner` is integrated).
- **✅ Standalone Packaging & Dependency Bundling Rule:** SwiftBot must be designed and built as a standalone, self-contained application. Do not require or expect users to install command-line dependencies (e.g., via Homebrew) or run shell setup scripts. Any external tool or executable must be bundled directly inside the application bundle (similar to the way the Cloudflare Tunnel `cloudflared` binary is bundled inside the app's `Resources` directory).

## SwiftMesh Stabilization (March 2026)

SwiftMesh is currently undergoing stabilization to address reliability issues:

- **Split-Brain Protection:** ALL mesh sync routes (`/v1/mesh/sync/*`) MUST validate the `leaderTerm`. 
  - **Rule:** `guard payload.leaderTerm >= currentLeaderTerm else { return HTTP 403 }`
- **Monotonic Cursors:** When updating replication cursors, verify that the new `lastSentRecordID` is chronologically newer than the existing one to prevent state regression.
- **Error Recovery:** Avoid `try?` on critical mesh networking. Log specific errors and implement retry logic where appropriate to prevent nodes from entering a "stale" state.

### ❌ Don't: Key mesh cursors by endpoint URL
**Problem:** URL changes during failover/reconfiguration can orphan replication state.
**Solution:** Use stable node identity keys (current implementation uses `nodeName`) and keep writes durable.

### ❌ Don't: Expect cursors to survive promotion
**Problem:** When a standby promotes to leader it starts a new term — old cursor state is irrelevant.
**Solution:** `promoteToLeader()` intentionally wipes `replicationCursors` and fires `onCursorsChanged([:])`; this is correct behavior, not a bug.

### ❌ Don't: Rebuild Patchy Discord embeds manually
**Problem:** Reconstructing content can drift from UpdateEngine formatting.
**Solution:** Use UpdateEngine `embedJSON` payloads directly in send path and only fallback to text when embed JSON is invalid/missing.

### ❌ Don't: Assume live gateway data for config UIs
**Problem:** Offline editing becomes impossible if metadata is cleared on stop/disconnect.
**Solution:** Keep and persist cached Discord metadata (`discord-cache.json`) and use it in selectors while offline.

### ❌ Don't: Add files without adding to Xcode target
**Problem:** Swift files not in the build target won't compile with the rest of the project.  
**Solution:** Add code to existing files like `Models.swift` or ensure file is in Xcode project.

### ❌ Don't: Forget `.id()` on list detail views
**Problem:** SwiftUI reuses view instances, causing state to leak between selections.  
**Solution:** Always add `.id(selectionID)` when showing detail view based on selection.

### ❌ Don't: Capture IDs in binding closures
**Problem:** Binding closures that capture IDs at creation time become stale.  
**Solution:** Always look up current selection inside the closure:
```swift
Binding(
    get: { 
        guard let currentID = getCurrentID() else { return defaultValue }
        return lookupValue(currentID)
    }
)
```

### ✅ Do: Use MainActor for UI updates
**Problem:** Updating @Published properties from background actors causes warnings.  
**Solution:** Use `await MainActor.run { }` or mark function `@MainActor`.

### ✅ Do: Use actors for thread safety
**Problem:** Concurrent access to mutable state causes data races.  
**Solution:** Use `actor` for classes with mutable state accessed from multiple contexts.

### ✅ Do: Save settings after changes
**Problem:** Settings changes lost on app restart.  
**Solution:** Call `app.saveSettings()` or `app.ruleStore.scheduleAutoSave()`.

## File Modification Checklist

When modifying this project, update these files:

- [ ] **This file** - If you discover new patterns or gotchas
- [ ] **ARCHITECTURE.md** - If you change core architecture

## Troubleshooting & Diagnostics (March 2026)

### Common Failure Modes:

- **401 Unauthorized (Auth Mismatch):** If sync, resync, or wiki-pull requests consistently return 401, verify that the requester is using `applyMeshAuth` (HMAC) and NOT just a plain `X-Cluster-Secret` header. Standardized mesh routes (`/v1/mesh/*`) *require* HMAC.
- **Standby Isolation:** If a Standby node doesn't receive sync pushes, check if its HTTP server is active (`snapshot.serverState == .listening`). If it's `.inactive`, it cannot receive pushes. Standby MUST run a server to participate in the mesh.
- **Split-Brain Overwrites:** If a node's state regresses after a failover, check the `leaderTerm` validation in its sync handlers. A demoted leader may still be trying to push stale state; the receiver MUST reject it if the incoming term is less than the current local term.
- **AI Icon Rendering Bug:** If the AI provider icons are falling back to the default "sparkles" image, ensure the code is using `NSImage(named:) != nil` for asset existence checks on macOS, as `Bundle.main.url` may fail for items in `.xcassets`.

## Debug Tips

### Bot won't connect
1. Check token is valid in Settings
2. Check console for WebSocket errors
3. Verify internet connection
4. Check Status tab for gateway event count

### Rules not triggering
1. Check rule is enabled (toggle in list)
2. Verify server ID matches connected server
3. Check notification channel is set
4. Look at Logs tab for execution info
5. Verify trigger conditions match event

### UI not updating
1. Check property has `@Published` in AppModel
2. Verify view has `@EnvironmentObject var app: AppModel`
3. Check MainActor isolation for UI updates
4. Look for SwiftUI view identity issues (missing `.id()`)

### Settings not persisting
1. Check `ConfigStore.save()` is called
2. Verify `~/Library/Application Support/SwiftBot/` exists
3. Check file permissions
4. Look at Logs for save errors

## Code Style

### Naming Conventions
- **Types:** PascalCase (`BotSettings`, `AppModel`)
- **Variables:** camelCase (`selectedRuleID`, `botToken`)
- **Functions:** camelCase with verb (`addNewRule`, `handlePayload`)
- **Constants:** camelCase (`eventBus`, `ruleStore`)

### SwiftUI Patterns
- Use `@State` for view-local state
- Use `@Binding` for child view connections
- Use `@EnvironmentObject` for app-wide state
- Use `@Published` in ObservableObject classes

### Async/Await
- Mark functions `async` when doing I/O or network
- Use `await` for async calls
- Use `Task { }` to create unstructured concurrency
- Use `@MainActor` for UI updates

## Project-Specific Patterns

### Message Template Variables
When rendering notification messages, these variables are available:
- `{userId}` - Discord user ID
- `{username}` - Display name
- `{guildId}` - Server ID
- `{guildName}` - Server name
- `{channelId}` - Channel ID
- `{channelName}` - Channel name
- `{fromChannelId}` - Previous channel (moves)
- `{toChannelId}` - New channel (moves)
- `{duration}` - Formatted duration (leaves)

Use `<@{userId}>` for user mentions and `<#{channelId}>` for channel mentions.

### Voice Event Keys
Voice presence keyed as: `"\(guildId)-\(userId)"`

### Discord API Patterns
- **WebSocket:** `wss://gateway.discord.gg/?v=10&encoding=json`
- **REST Base:** `https://discord.com/api/v10`
- **Auth Header:** `Authorization: Bot {token}`
- **Intents:** 37507 (guilds, voice, messages, members)

## Testing Checklist

Before marking changes complete:
- [ ] Build succeeds without warnings
- [ ] App launches and connects to Discord
- [ ] Modified features work as expected
- [ ] Existing features still work (no regressions)
- [ ] Settings persist across restart
- [ ] No console errors or warnings

## Resources

### Discord API Documentation
- Gateway: https://discord.com/developers/docs/topics/gateway
- REST API: https://discord.com/developers/docs/reference
- Intents: https://discord.com/developers/docs/topics/gateway#gateway-intents

### Swift Documentation
- Concurrency: https://docs.swift.org/swift-book/LanguageGuide/Concurrency.html
- SwiftUI: https://developer.apple.com/documentation/swiftui
- Apple Intelligence API reference project: https://github.com/gouwsxander/Apple-Intelligence-API

---

**Last Updated:** 2026-03-05  
**Purpose:** Quick reference for AI assistants and developers



## Future Feature Planning (March 2026)

### Implementation Guardrails for New Features:
- **API Checking**: Ensure the bot token is never logged. Use `KeychainHelper` for all retrieval.
- **Welcome Actions**: Implement a burst-guard in `AutomationService` to prevent spam during member raids.
- **Onboarding**: The `OnboardingView` must be part of the `RootView` navigation or a full-screen cover, gated by a `hasCompletedOnboarding` flag.
- **App Icon**: Wrap `NSApp` calls in `targetEnvironment(macOS)` or similar guards if cross-platform expansion is ever considered.
