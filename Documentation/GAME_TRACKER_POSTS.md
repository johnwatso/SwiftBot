# Game Tracker Discord posts

## Behavior

A ranked check evaluates each enabled target against its stored baseline and the existing `announceOn` trigger set. It then groups qualifying changes by destination channel, game and provider. It does not infer that those players played together. The existing configuration has one shared announcement style; this change does not introduce or overwrite per-player settings.

Card uses concise player sections with progress bars. Compact uses wide fields, one per player. Minimal uses text. Card and Compact share a heading and footer across each message, including rank-up/down labels, selected SR/rank data, next-threshold progress and explicit leaderboard movement where available. Each player gets a league symbol next to their name when rank sharing is enabled. Linked accounts appear as `Player name | @Discord account` in each player section; Discord resolves the account mention to its current display name. This does not enable pings: the existing Mention player setting still controls allowed mentions. Unlinked players keep a name-only heading. Ruby and unknown/inconsistent thresholds have no invented next-rank progress. Sessions put duration and each selected statistic in one place, with no default highlight-summary duplication. Values intentionally placed in a custom session title are omitted from matching fields.

The renderer packs complete sections into descriptions/fields and then packs embeds into messages. It enforces 2,000 content units, 4,096 description units, 25 fields per embed, 1,024 field-value units, 10 embeds and 6,000 aggregate embed-text units per message. Budgeting uses UTF-16 units, conservatively including all header/footer text. Splits retain the target IDs needed to advance only delivered players' baselines. Different destinations are never combined, even when the renderer is called directly.

Single-player custom rank titles remain supported. Combined posts use a shared game heading rather than repeating a player-specific template. Trigger choices and sharing choices remain independent. Normalization and backwards-compatible settings decoding remain in place.

## Delivery and retries

The check reserves its in-progress guard before club sync's first suspension point. Previously simultaneous manual/scheduled checks could both enter while club sync awaited.

Prepared ranked posts, exact JSON, intended settings/players, target baselines and a 24-character nonce are saved atomically before sends. Every acknowledged message advances only its own baselines and persists immediately. Storage errors stop delivery; a corrupt journal cannot silently reset. Both output guards remain in use.

The same prepared payload and `enforce_nonce` are used for an immediate retry and for a check retry within 120 seconds. The first-attempt timestamp is never extended by retries. Discord's nonce guarantee covers only the past few minutes, not indefinite exactly-once delivery. An older unknown outcome is held and exposed under Game Tracker's delivery review notice. Compare its exact preview with Discord, then choose Already delivered, Confirmed missing: retry, or Discard. A confirmed missing retry is an explicit operator decision and may duplicate a message if the comparison was wrong. Discard retains old baselines so a later check re-evaluates current settings. A changed destination, disabled/deleted target or changed style holds the old prepared post until reviewed; it is not silently sent under obsolete sharing settings.

This journal is for ranked checks. Session detection/delivery and cluster replication protocols were not redesigned; no cross-node exactly-once guarantee is made.

## Editor fixes

The previous fixed 440px preview plus label/control rows overflowed the controls' available width. The editor now has shrinkable, equal-width columns, vertically arranged control rows, wrapping segmented controls, and a single scrolling modal body. Below 1040px the preview stacks; Save/Cancel stay outside the scrolling body.

Preview requests render the unsaved draft with the same Swift renderer as delivery. Rank and Session tabs are independent of the One player/Combined players sample selector. Samples are explicitly fictional and never imply a party relationship. Selecting the test player refreshes previews and survives layout/tab re-renders. Late responses from dismissed editors cannot overwrite a new dialog. Save persists the draft; Cancel leaves stored settings intact. Send test uses the selected player's current channel and draft, and awaits the real send result instead of reporting that a background task was merely started. Test posts have a test footer; the combined test adds fictional, unmentioned companions to the selected player's channel only.

## Rank artwork provenance and fallback

Research checked on 11 December 2026:

- [Embark's official content-creator page](https://www.reachthefinals.com/content-creators) links an official [creator kit](https://drive.google.com/drive/folders/1JSitnSqeidY81nIOYzSJEeoFUa3_zc1T) for logos, branding and content. The accessible page does not establish a redistribution grant for a rank-icon set. The kit could not be inspected through the available research tool; this is not a claim that Embark has no such assets.
- [Embark's creator code of conduct](https://www.reachthefinals.com/code-of-conduct) says provided assets follow their guidelines; it is not treated here as a general game-art licence.
- The community [Ranked Leagues reference](https://www.thefinals.wiki/wiki/Ranked_Leagues) documents the ranked ladder, but a wiki's text licence is not assumed to license Embark's game artwork for redistribution.

No game-art files were copied or hotlinked. Until a suitable reusable set is verified, all layouts use platform-rendered Unicode league symbols (Bronze 🥉, Silver 🥈, Gold 🥇, Platinum 💠, Diamond 💎, Ruby ♦️) and explicit rank names. These are fallback symbols, not official THE FINALS badges. Missing or unsupported symbols leave the rank name readable. Emoji glyph appearance depends on the Discord client. There are no image attachments or external image-host dependencies for rank badges.

Discord constraints and nonce behavior were checked against the [official Message resource](https://docs.discord.com/developers/resources/message).

## Verification

Final Xcode Debug app build and focused test run: **107 passed, zero failures**. Includes 100-player/Unicode payload budgets across every layout, no lost target IDs across splits, destination isolation, combined headings/footers and league-symbol fallback, sharing/template privacy, promotions/demotions/Ruby, session summary de-duplication, persisted nonce/ack behavior, corruption refusal, and atomic history/baseline mutations preserving prepared posts. A mock URLSession verifies nonce and enforcement survive the real REST encoding path on original/retried requests. Existing metrics/provider/session and transport suites also pass.

Browser fixture checks cover separate Rank/Session previews, single/combined samples, player selection surviving layout changes, Save/reopen, Cancel, test-send selection, and desktop/narrow layouts with no horizontal overflow and reachable footer actions. No live Discord posts were sent. The tests do not simulate Discord's own deduplication service or guarantee exactly-once delivery after its nonce window, a disk failure, or a node failover.
