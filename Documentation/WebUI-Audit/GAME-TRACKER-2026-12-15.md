# Game Tracker GUI audit · 15 December 2026

> This audit records the original behavior. See the [implemented redesign and verification](GAME-TRACKER-IMPLEMENTATION-2026-12-15.md) for the current UI.

**Open on the roster. Give each game its own setup.** The roster already groups profiles by game and the editor filters providers by game. Keep both. The page feels like a finals.id control panel because key management and badge installation precede every player, and six of nine Automation rows manage one game's club.

**Fix Add Player first.** The current editor opens and validates a new profile but never submits it. Before adding another game, also fix how SwiftBot chooses a linked profile when a Discord session ends.

## What the first screen should answer

Who is tracked, in which game, and where will their updates go? In the two-game phone test the first player began at **955 px** on an **844 px** screen in Chromium. In the proposed layout the first player starts at **561 px** and all four profiles in the first group fit.

| Current two-game preview | Proposed Players | Proposed Games |
| --- | --- | --- |
| ![The phone opens on keys and badges](evidence/game-tracker-2026-12-15/two-390-top.webp) | ![Players, destinations, scores and game filter](evidence/game-tracker-2026-12-15/concept-390-players.webp) | ![Settings grouped under the game that supports them](evidence/game-tracker-2026-12-15/concept-390-games.webp) |

[Current desktop](evidence/game-tracker-2026-12-15/actual-1440-top.webp) · [Proposed Players](evidence/game-tracker-2026-12-15/concept-1440-players.webp) · [Proposed Games](evidence/game-tracker-2026-12-15/concept-1440-games.webp)

The proposals are static browser mockups using SwiftBot's existing controls. Orbit League and Orbit Stats are fictional test data. The mockups illustrate a possible design. They do not add a game or change the running app.

## Findings in priority order

### 1. Add Player cannot save today

**Reproduced in Chromium and WebKit.** Open Game Tracker, click Add Player, type `Nova#1234`, choose `#general` in the channel picker and click the [enabled Add Player button](evidence/game-tracker-2026-12-15/actual-1440-add.webp). The dialog stays open with no feedback. Both the header and game-level Add paths throw when opening a new draft. No update request was sent on submission.

[The editor](../../Sources/SwiftBot/Resources/admin/js/views/gametracker.js#L850) evaluates `existing.displayName` for the delete confirmation even when there is no existing player. Execution stops before the save listener is attached. Bind deletion only for existing profiles. Test both entry points with a successful save, a refused save retaining the draft and an accepted write followed by a failed refresh. Retry must repeat only the read.

### 2. Setup crowds out the roster and hides available games

[Connections and Announcements precede Players](../../Sources/SwiftBot/Resources/admin/index.html#L419). Post Settings duplicates the announcement style row. The [grouping logic](../../Sources/SwiftBot/Resources/admin/js/views/gametracker.js#L301) drops every game with zero profiles. When Orbit League had a provider but no players, the provider appeared under Connections and the game itself was only discoverable in Add Player.

| First player, measured from viewport top | Desktop 1440 × 940 | Phone 390 × 844 |
| --- | ---: | ---: |
| [Stock fixture](evidence/game-tracker-2026-12-15/actual-390-top.webp) | 538 px | 896 px |
| [With the optional team key offered](evidence/game-tracker-2026-12-15/team-390.webp) | 597 px | 1,020 px |
| Two games and two providers | 597 px | 955 px |
| Proposed two-game roster | 313 px | 561 px |

Measurements use Chromium. The stock fixture omits the team-key option that the [Swift snapshot](../../Sources/SwiftBot/AppModel+AdminWeb.swift#L3944) enables for finals.id. On [narrow rows](evidence/game-tracker-2026-12-15/two-390-players.webp), the player ID also pushes the channel out of view. Prioritise the destination on phones, keep the full ID available in the editor and name each tracking switch with the player and game.

### 3. Removing THE FINALS leaves its features behind

[Orbit League alone](evidence/game-tracker-2026-12-15/solo-1440-top.webp) still shows THE FINALS badges and requests a finals.id key even when the catalog contains no such provider. [Six club rows](evidence/game-tracker-2026-12-15/actual-1440-automation.webp) render even with both club objects absent. A rating of 1,640 MMR displays as 1,640 SR.

Swift already defines [a score unit per game](../../Sources/SwiftBot/Models/GameTrackingModels.swift#L24). The [web catalog](../../Sources/SwiftBot/AdminWebServer.swift#L759) omits it and the [roster](../../Sources/SwiftBot/Resources/admin/js/views/gametracker.js#L310) appends SR. Expose the unit and supported features for each game and provider pairing. Show [club controls](../../Sources/SwiftBot/Resources/admin/js/views/gametracker.js#L399) and [badges](../../Sources/SwiftBot/Resources/admin/js/views/gametracker.js#L525) only where supported. Hide unsupported controls and explain setup for supported but disconnected ones.

### 4. Post settings mix incompatible stats and ambiguous destinations

Selecting the Orbit profile still offered kills, K/D and damage alongside podiums. The [editor](../../Sources/SwiftBot/Resources/admin/js/views/gametracker.js#L579) merges metrics from every catalog provider by ID and saves [one shared style](../../Sources/SwiftBot/AppModel+AdminWeb.swift#L4243). Two profiles for the same Discord member produced identical “Test with John → #general” choices. [Editor capture](evidence/game-tracker-2026-12-15/two-1440-style.webp) shows the mixed controls. The fixture intercepts preview requests, so the loading message is outside this finding.

Keep layout and mention preferences as shared defaults. Filter triggers, stats, placeholders and sample types to the selected game and provider. Label the test target with game, profile, server and channel. State what Send test will send before the click. Preserve existing defaults when introducing optional overrides.

### 5. A missing game can silently change an existing profile

In a simulated catalog change, the roster correctly kept a THE FINALS profile visible. Opening it and pressing Save without changing a field submitted its existing ID with `orbit` and `orbitData`. The [editor reads the first available choice](../../Sources/SwiftBot/Resources/admin/js/views/gametracker.js#L802) during validation. A real, accepted change of game or provider [clears the baseline](../../Sources/SwiftBot/AppModel+FinalsID.swift#L395). Only the outgoing fixture request was observed.

Preserve unavailable selections, disable ordinary saving until explicitly resolved and explain the baseline reset before switching identities. Replace the universal `name#1234` hint with provider-specific guidance. The [disconnected editor](evidence/game-tracker-2026-12-15/empty-1440-add.webp) points to macOS Settings while the WebUI already offers Connect. Let admins connect from the draft and return with their entries intact.

## Two runtime issues that affect the design

These findings come from Swift source review. No live Discord delivery or provider calls were made.

- **A member with two profiles could post to the wrong channel.** [Presence tracking](../../Sources/SwiftBot/Services/GamePresenceSessionTracker.swift#L51) distinguishes games, but [session completion](../../Sources/SwiftBot/AppModel+GameSessions.swift#L64) picks the [first enabled profile for the Discord user](../../Sources/SwiftBot/Models/GameTrackingModels.swift#L520). Resolve the game from the activity before selecting a profile and destination. Skip unmatched or ambiguous sessions. Test the same member in two games with separate channels and with the roster order reversed.
- **One incomplete provider can stop other games' checks.** [Readiness](../../Sources/SwiftBot/Models/GameTrackingModels.swift#L554) checks every active provider before [polling begins](../../Sources/SwiftBot/AppModel+FinalsID.swift#L217). Show readiness by game. Skip unconfigured providers while letting ready games continue. Preserve existing ownership, delivery review and duplicate prevention checks.

## Recommended layout and implementation order

Keep the Game Tracker sidebar entry and Aurora styling. Follow [Recordings](../../Sources/SwiftBot/Resources/admin/js/views/recordings.js#L1735) for the mode switch and filters, and [Patchy](../../Sources/SwiftBot/Resources/admin/js/views/patchy.js#L129) for a monitored collection.

| View | Primary task | Scope |
| --- | --- | --- |
| **Players** · default | Find, add, pause or edit a profile. Review recent activity with game names. | All games by default. Offer a game filter when multiple titles are available. A group's Add action preselects its game. |
| **Games** | Discover supported titles, connect a provider and configure its features. | Include games with zero profiles and a first-player action. Keep credentials shared by provider. THE FINALS owns club sync, recap and badges. |
| **Defaults** | Set the daily schedule, session policy and shared Discord appearance. | Label the scope explicitly. Show game-specific overrides in Games. |

1. Restore creation and protect existing identities. Add regression coverage alongside the current edit tests.
2. Move setup out of the roster. Use the existing [provider registry](../../Sources/SwiftBot/Services/GameProviderRegistry.swift#L8) and [catalog](../../Sources/SwiftBot/Models/GameTrackingModels.swift#L143). Extend the web payload with score units, ID guidance, supported features and readiness. Keep the existing schedule and style as defaults.
3. Before shipping another game, test routing, partial readiness and a game with no ranks. A new ranked title still needs a Swift provider and game metadata. The shared page should render it without a new game-name conditional. A unique feature can have its own settings under the relevant game.

**Acceptance check** — Load a second game with a numeric ID, a different score unit and no clubs. Find it before adding anyone. Add a player, verify the correct unit and test destination, then disconnect the second provider. The first game must continue checking. Remove THE FINALS from the test catalog and verify that no finals.id prompts, badges or club controls remain.

## Verification scope

Audited the working tree based on `99ea7ab5` with the [local preview fixture](../../Tools/AdminPreview/regression/fixture.cjs). Chromium and WebKit covered desktop light and phone dark for the stock and two-game rosters, plus desktop checks for an empty second game, a missing original game and an Orbit-only catalog. All writes were intercepted. The second game existed only in the browser's local response. The phone and desktop proposals were rendered separately in Chromium.

The six existing Game Tracker tests selected from `gametracker.test.cjs` and `reliability.test.cjs` passed. They cover post-style recovery, key removal and refused actions. The separate creation probes failed in both engines. This audit changes documentation only.
