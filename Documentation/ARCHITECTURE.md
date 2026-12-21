# Technical Architecture

This document provides a high-level overview of the SwiftBot application architecture for AI assistants and developers.

## Project Overview

**Type:** Native macOS Application  
**Framework:** SwiftUI  
**Language:** Swift with Concurrency (async/await, actors)  
**Platform:** macOS 26+
**Build System:** Xcode Project + Swift Package Manager
**Local package linked by SwiftBot:** `Sources/UpdateEngine`

## Core Components

Recording sharing is a local opt-in using Ruru's generic resource catalogue.
Each Mac reports one authenticated library endpoint; SwiftBot combines full peer
lists in Recordings and resolves playback through stable node IDs. Serving works
on Primary and Fail Over nodes independently of Discord lease ownership. Video
travels from its SwiftBot owner through the viewer's SwiftBot website; Ruru holds
only the endpoint directory. WebUI SwiftMesh → Pair SwiftBot offers the local sharing
choice and carries it into native confirmation via an optional link hint. Local
confirmation installs the enrollment identity and inherited Ruru connection, and
automatically proposes this Mac's HTTPS website for operator approval. Sharing
is checkpointed independently of generic settings saves; approved directory
origins remain the routing authority. Setup, compatibility and limits are documented in
[Recording coordination](RECORDING_COORDINATION.md).

The browser homepage is selected by runtime ownership: managed nodes serve
`admin/standby.html`, while active Primary/Standalone nodes serve the normal
dashboard. The lightweight public role probe refreshes open pages on promotion
or loss of ownership without restarting the HTTP listener. Standby visitors see
status instead of locked feature tabs; authenticated media and mesh handlers
remain independent. Server-side write guards remain the authority for edits.
Ruru participant reports include this Mac's optional credential-free HTTPS Web
UI origin, independently of recording sharing. Ruru can link to the fresh new
owner's website in failover/recovery alerts; an advertised URL is not a
reachability test and never changes ownership permission.

Started Ruru-backed standbys now request exclusive ownership on a serial
five-second retry loop, independently of peer-health monitoring and Preferred
Primary. Local takeover preflight checks configuration, token, snapshot and
credential approval before acquisition and again after the grant. In-flight
configuration/credential imports block activation; replaced-connection replies
cannot install permission. Discord output still independently enforces the
monotonic lease deadline. The native console separates these local checks from
transport health and Ruru-reported diagnostics. Stopped nodes and Workers never
join the automatic acquisition loop. The coordinated return protocol remains;
its automatic preferred-primary scheduling trigger is still outstanding.

### 1. Application Layer
- **File:** `SwiftBotApp.swift`
- **Purpose:** SwiftUI App entry point
- **Key:** Initializes `AppModel` as `@StateObject`

### 2. State Management
- **File:** `AppModel.swift`
- **Class:** `AppModel` (MainActor, ObservableObject)
- **Responsibilities:**
  - Bot lifecycle management (start/stop)
  - Settings persistence
  - Gateway event handling
  - Command processing
  - Voice presence tracking
  - Rule engine coordination
  - Plugin management via `PluginManager`
  - Patchy monitoring scheduler and delivery orchestration
  - Discord metadata caching for offline configuration
- **Key Properties:**
  - `eventBus: EventBus` - Event system for plugins
  - `automationStore: AutomationStore` - Automations and Moderation rules
  - `service: DiscordService` - Discord API service
  - `pluginManager: PluginManager` - Plugin lifecycle

### 3. Discord Communication
- **File:** `DiscordService.swift`
- **Actor:** `DiscordService`
- **Responsibilities:**
  - WebSocket Gateway connection (wss://gateway.discord.gg)
  - REST API calls (https://discord.com/api/v10)
  - Heartbeat management
  - Voice state tracking
  - Rule action execution
  - On-device AI replies for DMs and guild mentions (when enabled)
  - Shared AI prompt/message composition path for consistent local reply behavior

### 4. Data Models
- **Directory:** `Sources/SwiftBot/Models/` (Modular structure)
- **Files & Contents:**
  - `Automations.swift` — Unified step-based automation rule, trigger, and filter data models.
  - `BotSettings.swift` — Core system and user preferences (non-sensitive preferences persist to `settings.json`).
  - `ClusterModels.swift` — Core data transfer objects, heartbeats, and cluster states for SwiftMesh.
  - `EventBus.swift` — Event protocol, type-safe Pub/Sub event bus, and tokens.
  - `AppSharedTypes.swift` / `BotStateModels.swift` / `GatewayModels.swift` — Platform diagnostic, logging, and gateway payloads.

### 5. Persistence
- **File:** `Persistence.swift`
- **Actors:**
  - `ConfigStore` - Saves/loads `BotSettings` to JSON
  - `RuleConfigStore` - Saves/loads `[Rule]` array to JSON
  - `DiscordCacheStore` - Saves/loads cached Discord metadata (`DiscordCacheSnapshot`)
- **Storage Location:** `~/Library/Application Support/SwiftBot/`
- **Files:** `settings.json`, `rules.json`, `discord-cache.json`
- **Class:** `LogStore` (@MainActor) - In-memory log with 500 line limit
- **Class:** `MeshCursorStore` (actor) - Durable SwiftMesh replication cursor storage (`mesh-cursors.json`)

### 6. User Interface
- **Main View:** `RootView` - A modern, responsive multi-section `NavigationSplitView` container styled under standard macOS HIG.
- **Sidebar:** the host console — Overview (`ConsoleOverviewView`), Discord, Web Interface, SwiftMesh, Integrations, Recordings and Activity. Feature pages (commands, automations, moderation, Patchy, Sweep, Lookup, Announcer, Apple Intelligence, Analytics, Rewind, Game Tracker, Welcome Flow) exist only in the admin WebUI (`Resources/admin/index.html`).

### 7. UpdateEngine Package + Patchy Runtime Use
- **Path:** `Sources/UpdateEngine`
- **Package Product:** `UpdateEngine` (library target)
- **Status:** Integrated for Patchy source monitoring and Discord delivery. Core package remains source-agnostic.
- **Purpose:** Provide reusable update-source abstractions and identifier-based change detection used by Patchy runtime scheduling.
- **Core API Surface:**
  - `UpdateSource` protocol (`sourceKey`, `fetchLatest()`)
  - `UpdateItem` protocol (`sourceKey`, `identifier`, `version`)
  - `UpdateChecker` actor for identifier comparison and save
  - `VersionStore` async protocol (`JSONVersionStore`, `InMemoryVersionStore`)
  - `CacheKeyBuilder` for base and scoped keys (including per-guild keys)
- **Built-in source implementations:**
  - `NVIDIAUpdateSource`
  - `AMDUpdateSource` (summary extraction prioritizes Highlights, then Fixed Issues, then first meaningful paragraph)
  - `IntelUpdateSource` (`cacheKey`/`sourceKey` = `intel-default`, identifier = vendor version)
  - `SteamNewsUpdateSource`
  - Apple releases and GitHub monitoring. The app supplies local GitHub credentials and applies repository and branch preferences.
- **Architectural decisions:**
  - Vendor-agnostic source abstraction via protocols.
  - Identifier-based caching (stable item IDs) instead of version-only comparisons.
  - Runtime-owned scheduling/delivery in `SwiftBotApp` (not in UpdateEngine core).
  - Source modules handle vendor-specific parsing/networking while keeping `UpdateChecker` + `VersionStore` generic.
  - Patchy runtime uses UpdateEngine outputs (`embedJSON`) as Discord payload source of truth.

### 8. Sweep channel housekeeping

[The Sweep guide](SWEEP.md) covers matching, review, activation and migration. `Services/SweepPlanning.swift` owns immutable message matching, source-specific recommendations and deterministic plans. The local analyser uses observations only as context. `SweepService` owns the scheduler, the read-only scan queue, short-lived simulation approvals, history and the versioned store. A successful simulation binds a single-use ID to the complete configuration, its saved revision and planned deletion IDs. The editor cannot activate a changed draft with that ID. Manual live execution repeats the read and checks the candidate set. Scheduled work uses the last approved configuration and computes a new plan each time.

`AppModel+AdminWeb` supplies scan targets and bridges admin requests. The editor uses draft preview and policy update for both creation and edits. The old shortcut creation and direct suggestion application endpoints are retired. The live dispatcher verifies the Discord server and channel, captures the output grant before reading, and checks the same grant, rule revision and pauses through deletion and rate-limit retries. An accepted Discord write cannot be recalled. The service keeps unconfirmed counts separate from successful deletions.

`Sweep/sweep-policies.json` version 2 contains `scopedPolicies`. A v1 import blocks cleanup pending review. SwiftMesh retains its existing dedicated pull channel. Simulation approvals never cross machines.

## Data Flow

### Gateway Event Flow
```
Discord Gateway WebSocket
    ↓
DiscordService.receiveLoop()
    ↓
DiscordService.handleGatewayPayload()
    ↓
AppModel.handlePayload()
    ├→ handleMessageCreate() → executeCommand()
    ├→ handleVoiceStateUpdate() → EventBus.publish(VoiceJoined/Left)
    ├→ handleReady()
    └→ handleGuildCreate()
```

### Automation flow

`AutomationService.dispatch` evaluates `Automations.Rule` for a gateway or scheduled event. Moderation runs first. A destructive moderation action suppresses ordinary rules. Delays checkpoint progress and release the receive loop. Webhook delivery rechecks the original output permit after URL validation.

### Admin and media ownership

`AdminWebServer` keeps session, authorization, CSRF, rate and failover checks ahead of feature routing. Network and TLS listeners share framing checks. The app supplies typed feature handlers. `MediaActivity` isolates playback counter and export job observation from application-wide state. Recording scans and artwork resolution run outside view code.

### EventBus Flow (Plugins)
```
AppModel.handleVoiceStateUpdate()
    ↓
EventBus.publish(VoiceJoined/Left)
    ↓
WeeklySummaryPlugin (subscriber)
    ↓
Update voiceDurations dictionary
```

## Key Design Patterns

### Actor Isolation
- `DiscordService` is an actor for thread-safe WebSocket/REST operations
- `ConfigStore`, `RuleConfigStore` are actors for safe file I/O
- `MeshCursorStore` is an actor for safe failover cursor durability
- `AppModel` uses `@MainActor` for UI binding

### Async/Await
- All network operations use Swift Concurrency
- Gateway events processed asynchronously
- Plugin subscriptions support async handlers

### Publish/Subscribe (EventBus)
- Decoupled event system for extensibility
- Type-safe event subscriptions
- Async handler support
- Used by plugin system

### MVVM Pattern
- `AppModel` = ViewModel
- SwiftUI Views = View layer
- Shared model types in `Sources/SwiftBot/Models/`

## Important Implementation Details

### Discord Gateway Opcodes
- **0** - Dispatch (events like VOICE_STATE_UPDATE, MESSAGE_CREATE)
- **1** - Heartbeat request from server
- **2** - Identify (sent on connect)
- **3** - Presence update
- **7** - Reconnect
- **9** - Invalid session
- **10** - Hello (contains heartbeat_interval)
- **11** - Heartbeat ACK

### Voice State Tracking
- Maintains `joinTimes: [String: Date]` keyed by `"guildId-userId"`
- Tracks `activeVoice: [VoiceMemberPresence]` for UI display
- Calculates duration on leave events
- Publishes `VoiceJoined` and `VoiceLeft` events to EventBus

### On-Device AI
- Uses `FoundationModels` framework when available
- macOS 26.0+ required for `SystemLanguageModel`
- Falls back gracefully if unavailable
- Controlled by `settings.localAIDMReplyEnabled`
- Uses a shared prompt-composition path to keep direct and rule-triggered replies consistent

## SwiftMesh High Availability (March 2026 Stabilization)

SwiftMesh is undergoing stabilization to improve reliability and comply with new safety standards:

- **Phased Implementation (Complete through Phase 3):**
  - **Phase 1:** Leader election, health monitoring, promotion safety.
  - **Phase 2:** Incremental conversation sync, gap detection, durable cursors.
  - **Phase 3:** Wiki cache replication.
- **Stabilization Guardrails:**
  - **Standby Server:** Standby nodes MUST run an HTTP server and register with the leader. This allows the leader to push conversation sync and worker registry updates to the standby in real-time.
  - **Strict Term Validation:** Stale leader notifications, worker registry and conversation sync return HTTP 409.
  - **Replication Monotonicity:** Cursors must advance forward and only forward to prevent data regressions.
  - **Clean Build Targets:** All test helpers and non-production logic are being moved out of the production targets.
- **Current Mesh Networking Policy (2026-03-07):**
  - Internet hosts are allowed for peer addresses (not LAN-only), with unsafe targets blocked (metadata/wildcard hosts).
  - Peer URLs without explicit port normalize to configured mesh port (`clusterListenPort`, default `38787`), not implicit `:80`/`:443`.
  - Mesh auth stays fail-closed: non-`/health` routes require valid HMAC when a shared secret is configured.
  - The coordinator owns live leadership and restores the durable term. Ruru arbitrates managed ownership. Legacy peer-only deployments remain vulnerable to partitions. See [SwiftMesh reliability](SWIFTMESH_RELIABILITY.md).
  - Leader registration path stores callback address from observed source host plus declared listen port for better real-world reachability.

## Coding Standards & Performance

### 1. Separation of Concerns (Test/Production)
- **Production Code:** Must only contain logic for the application's runtime. No `test*` methods or automated test-only logic.
- **Diagnostic Logic:** User-facing diagnostics (e.g., connection tests) are production features and should follow the standard naming convention (e.g., `runTest...`).
- **Release Stability:** No logic required for a "Release" build should be gated by `#if DEBUG`.

### 2. Memory & Performance

### Purpose
The optional Music Link Watcher listens only in administrator-selected text channels. When someone shares a supported Spotify, Apple Music, YouTube, YouTube Music, or SoundCloud track link, SwiftBot replies with Apple Music, Spotify, YouTube Music, and YouTube listening links.

It never watches a whole server by default, never responds to bot messages or playlists, and does not download or play audio.

### Components
- `MusicLinkDetector` — recognises only trusted, track-shaped public URLs and ignores playlists.
- `MusicLookupService.searchTrack(forMusicURL:)` — reads the YouTube Music preview for the video ID to get the full artist credits, with YouTube oEmbed as a fallback. It checks the title, version and artists against the Apple catalogue in the link’s region or the Mac’s region, then tries Australia (New Zealand if Australia was first). Without a confident match the card keeps the shared metadata and uses a search link. Other providers keep their existing oEmbed or Apple slug lookup.
- `MusicLinkWatchSettings` — opt-in enabled state plus selected channel IDs, configured from the native `/music` gear or the Web UI Commands page.

### Framework Fit
- No new SPM dependencies
- `AppModel.handleMessageCreate()` — checks selected guild text channels before other message handling.
- `AppModel.send()` — sends a concise cross-platform link card after a match.
- `BotSettings.musicLinkWatch` — persists the explicit channel selection.

### Data Flow
```
User posts message with music URL
    ↓
AppModel.handleMessageCreate()
    ↓
MusicLinkDetector.firstTrackURL(in: content)
    ↓
MusicLookupService.searchTrack(forMusicURL:)
    ↓
AppModel.send(channelId, cross-platform links)
```

## Plugin System

### Interface
```swift
protocol BotPlugin {
    var name: String { get }
    func register(on bus: EventBus) async
    func unregister(from bus: EventBus) async
}
```

### Current Plugins
- **WeeklySummaryPlugin** - Accumulates voice duration by userId

### Adding New Plugins
1. Create class conforming to `BotPlugin` alongside the other plugins
2. Implement `register()` to subscribe to events
3. Store subscription tokens for cleanup
4. Implement `unregister()` to clean up
5. Add to `PluginManager` in `AppModel.init()`

## File Organization

### Build Target Structure
```
SwiftBot.xcodeproj
└── SwiftBot (target)
    ├── SwiftBotApp.swift (entry point)
    ├── AppModel.swift (main state)
    ├── DiscordService.swift (Discord API communication actor)
    ├── ClusterCoordinator.swift (SwiftMesh cluster HTTP server and replication orchestration)
    ├── Persistence.swift (durable actor stores for configs/rules/cursors/cache)
    ├── HelpEngine.swift (built-in manual commands indexer)
    ├── Sources/SwiftBot/
    │   ├── Models/
    │   │   ├── Automations.swift (IFTTT step-based rules and variables models)
    │   │   ├── BotSettings.swift (non-sensitive preferences)
    │   │   ├── ClusterModels.swift (mesh data types)
    │   │   └── EventBus.swift (event hub engine)
    │   ├── Services/
    │   │   ├── CommandProcessor.swift (bot slash and manual commands processing)
    │   │   ├── DiscordIdentityRESTClient.swift (identities parsing)
    │   │   ├── GatewayEventDispatcher.swift (WebSocket routing)
    │   │   └── TextChannelAnnouncer.swift (outbound announcer)
    │   ├── Security/
    │   ├── Resources/
    │   │   └── cloudflared (bundled dependency for Cloudflare Tunnel)
    │   └── [Views].swift (RootView, ConsolePages, ConsoleOverview/, SwiftMeshView, etc.)
    └── Sources/UpdateEngine (local Patchy library)
```

## Testing Strategy

### Automated Testing (XCTest)
- **`Tests/SwiftBotTests/ClusterSecurityTests.swift`** — 6 tests: shared-secret enforcement, SSRF guards, request body caps
- **`Tests/SwiftBotTests/MeshFailoverTests.swift`** — 7 tests: standby promotion, term monotonicity, worker re-registration
- **`Tests/SwiftBotTests/MeshSyncTests.swift`** — 5 tests: incremental push, duplicate no-op, resync from cursor, paginated convergence, cursor reset on promotion
- **Total:** 18 automated tests covering cluster security, failover, and sync behavior

### Manual Testing
- Bot connection/disconnection
- Voice presence tracking
- Rule creation and triggering
- Command execution
- Settings persistence

### Key Test Scenarios
1. **Multiple Rules:** Create 3+ rules, verify independent editing
2. **Voice Events:** Join/leave/move voice channels, check notifications
3. **Gateway Reconnection:** Kill network, verify reconnect
4. **Rule Engine:** Test all trigger types and conditions
5. **Persistence:** Restart app, verify settings/rules restored

## Performance Considerations

### Memory
- Log entries capped at 500 items (LogStore)
- Activity events capped at 20 items (AppModel)
- Voice log capped at 200 items (AppModel)
- Patchy debug log capped in-memory (AppModel)

### Network
- Single WebSocket connection per bot instance
- REST API calls throttled by Discord (rate limiting)
- Heartbeat every ~41 seconds

### Concurrency
- Gateway receive loop runs continuously in Task
- Heartbeat in separate Task
- All rule evaluation on MainActor
- File I/O isolated in actors
- UpdateEngine checker/store APIs are actor-based for async-safe cache access

## Error Handling

### Gateway Errors
- Reconnect on WebSocket errors (op 7)
- Re-identify on invalid session (op 9)
- Graceful disconnect on user stop

### Rule Execution
- Silent failure on REST errors (no UI disruption)
- Logs errors to stats.errors counter

### File I/O

A missing settings file starts configuration recovery. Existing credentials are retained, with automatic startup disabled for a recovered bot token. An unreadable file, malformed JSON or inaccessible credential stops startup and blocks default saves. Recover access or restore a known-good file and restart. Mesh snapshot recovery runs before loading dependent stores.

## Security Notes

### Token Storage

`ConfigStore` and `SwiftMeshConfigStore` write scrubbed settings atomically after credential storage. Migration verifies destination values before removing legacy data. Keychain updates across accounts and file writes are separate operations. A failed batch invalidates cached values for retry. See [account ownership](AI_CONTEXT.md#keychain-accounts).

### Permissions
- Requires bot token with appropriate intents (37,767)
- Bot setup uses a bot token. Web administration supports Discord OAuth.

**Last Updated:** 2026-12-21
**Maintained By:** AI Assistant  
**Purpose:** Context for code modifications and architectural decisions

---

## Implemented Core Subsystems (Shipped 2026)

All previously planned extensions have been successfully integrated as core subsystems:

### 1. API Diagnostics & Debugging (Shipped)
- **Features:** Gateway/REST diagnostics, latency monitoring, privilege permissions verification, rate-limit warnings, and gateway events charts.
- **Components:** gateway metrics tracking in `AppModel.swift` and the console Overview.

### 2. Welcome & Member Automations (Shipped)
- **Features:** Integrated voice channel, member join/leave, reaction added, and slash command triggers in the general automations system.
- **Components:** `AutomationService` and the WebUI automation editor.

### 3. Onboarding Splash Flow (Shipped)
- **Features:** A seamless `OnboardingView` that guides the user through token setup, privileged intent checks, permissions verification, and dynamic OAuth2 bot invite link generation.

### 4. Dynamic Beta App Icon (Shipped)
- **Features:** Automatic Dock icon runtime swaps (`NSApp.applicationIconImage`) based on `-beta` build environment checks.

### 5. Analytics & Context-Aware AI (Shipped)
- **Features:** Engagement and message volume analytics tracking (WebUI Analytics, `CommunityStatsStore`), unified AI reply generation leveraging local LLMs and Apple Intelligence, and context variables parsing.
