# Game Tracker redesign · 15 December 2026

Game Tracker opens on **Players**. In the [audit](GAME-TRACKER-2026-12-15.md) the first profile started 955 px down a 390 × 844 phone screen with two games. It now starts at 561 px. All four profiles in the first group fit, including their Discord destinations. On desktop the first profile moved from 597 to 313 px.

| Players | Games | Defaults |
| --- | --- | --- |
| ![Search and filter profiles](remediation/game-tracker-2026-12-15/multi-390-players.webp) | ![Manage connections and game features](remediation/game-tracker-2026-12-15/multi-390-games.webp) | ![Schedule checks and set shared preferences](remediation/game-tracker-2026-12-15/390-defaults.webp) |

[Desktop roster](remediation/game-tracker-2026-12-15/multi-1440-players.webp) · [Two games](remediation/game-tracker-2026-12-15/multi-1440-games.webp) · [Add player at 320 px](remediation/game-tracker-2026-12-15/320-add.webp) · [Discord preview](remediation/game-tracker-2026-12-15/1440-posts.webp)

THE FINALS via finals.id remains the only live integration in this build. Orbit League and Orbit Stats are fictional entries injected into the local preview response.

## What changed

- **Players** searches profiles, game names and channels. A game filter appears when multiple titles are available. Both Add paths save. Connecting from a draft preserves the entered fields. A missing selection stays visible and blocks saving until resolved. Changing game, provider or player ID requires confirmation because it clears the baseline.
- **Games** lists every catalog game, including empty ones. Connections belong to providers. The game and provider determine the score unit, statistics, triggers, ID hint and available tools. Club sync, weekly recap and rank badges live under THE FINALS.
- **Defaults** controls daily checks, sessions and shared post appearance. Existing installations retain their saved style. Saving under Games creates a complete style override for that game and provider. **Use defaults** removes it. Test sends show the profile and destination, require confirmation and carry the expected channel ID.
- **Runtime** checks ready ranked profiles even if another profile needs setup. Discord sessions require one enabled profile for the member and activity name, ignoring case and surrounding whitespace. Unmatched and ambiguous links are skipped. The roster warns about duplicates. Queued posts still require unchanged players, destination and applicable style.

## Adding a game

1. In [GameTrackingModels.swift](../../Sources/SwiftBot/Models/GameTrackingModels.swift), add a stable `GameID`, display name matching the Discord activity, symbol and score unit. Add its tier mapping in [GameRankTiers.swift](../../Sources/SwiftBot/Models/GameRankTiers.swift), returning `nil` for a game without tiers. Keep persisted IDs stable.
2. Add the game to a compatible provider’s `supportedGames`, or define a `GameProviderID` and descriptor in `GameProviderCatalog`. Set capabilities, metrics, authentication, ID hint and a valid credential probe. A provider shares its keys and metric set across its supported games. A presence-only descriptor can leave capabilities and metrics empty. Leave club and badge fields unset unless the matching backend tools exist.
3. For a new ranked API, implement `GameRankProvider` and register the client in [GameProviderRegistry.swift](../../Sources/SwiftBot/Services/GameProviderRegistry.swift). Verify error handling for credential checks and private profiles in [AppModel+FinalsID.swift](../../Sources/SwiftBot/AppModel+FinalsID.swift). For match details, implement the provider lookup in [AppModel+GameSessions.swift](../../Sources/SwiftBot/AppModel+GameSessions.swift) before advertising `latestSession`. Basic sessions use Discord presence alone.
4. The [web snapshot](../../Sources/SwiftBot/AppModel+AdminWeb.swift) supplies the catalog to [Game Tracker](../../Sources/SwiftBot/Resources/admin/js/views/gametracker.js). Existing features need no game-name checks or extra page. For new metrics, extend the Swift metric model and rendering logic. Exercise a zero-player catalog, disconnected provider, multiple profiles and a missing title with the [browser fixture](../../Tools/AdminPreview/regression/workflows.test.cjs).

## Verification

The Debug build and 1,061 Xcode tests passed, including packaging, settings migration, ambiguous links and partial readiness. The WebUI unit suite passed all 18 checks. The full Chromium and WebKit suite passed 170 tests before the additional connection and reset cases. Focused reruns cover those cases and the final test destination.

The local preview intercepted writes. The post screenshot uses the Swift sample renderer. No live Discord posts, key changes or provider calls were made. Swift routing tests exercise wrong activities and duplicate profiles in both orders. End-to-end checks with two live games require a second Swift integration.

The visual suite captured 39 states at two widths in both themes. The gallery and Recordings peer captures were byte-identical. Compare the roster on [desktop](remediation/game-tracker-2026-12-15/gametracker-1440.webp) and [phone](remediation/game-tracker-2026-12-15/gametracker-390.webp), or a refused check on [desktop](remediation/game-tracker-2026-12-15/game-refusal-1440.webp) and [phone](remediation/game-tracker-2026-12-15/game-refusal-390.webp).
