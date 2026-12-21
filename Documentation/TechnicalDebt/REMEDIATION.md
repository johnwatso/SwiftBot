# SwiftBot remediation

Baseline `5de65baa` on clean main, local integration on `codex/remediation`. The audit covered an earlier dirty checkout. P0 protects data and output ownership. P1 covers build reliability and regression risk. P2 covers maintenance.

|ID|Validated finding|Priority|Owner|Depends on|Status and implementation|Verification and remaining risk|
|---|---|---|---|---|---|---|
|C1|Only Pages and WebUI workflows|P1|Codex CI|M7|In progress|Remote runs pending|
|C2|Legacy helper invokes missing package|P1|Lead|H6|Review usage|ShipHook owns stable|
|C3|Unpublished pin claim rejected|P1|Lead|none|Retain revision|Fresh anonymous Git fetch succeeded, inventory present|
|C4|Admin coupling and mixed responsibilities|P2|Lead, transport|M3|Incremental|Size alone does not measure risk|
|C5|App compiles independent fork|P1|Lead|H7|Compare providers|Check store compatibility|
|H1|Webhook lacks permit|P0|Lead|none|In progress|Cannot recall accepted writes|
|H2|Ignored credential failures|P0|Lead|none|In progress|Simulate failures under XCTest|
|H3|Read errors and permission failures|P0|Lead|H2|In progress|Exercise recovery|
|H4|37 tracked conflicts|P1|Lead|none|Compare copies|Preserve unique content|
|H5|Actions use tags, dependency hashes intentional|P1|Codex CI, Lead|C1|Keep pins|Verify locks|
|H6|Old feed URLs in docs|P1|Lead|none|Correct references|Live stable matches docs byte for byte|
|H7|Sleep and indirect coverage|P1|All|C5|Add targeted cases|Keep genuine integration skips|
|H8|Global UI state and repeated rules|P2|Codex Web|M9|In progress|Fixture checks pending|
|M1|Artwork and file work in view|P2|Claude, Lead|none|In progress|Preserve UI|
|M2|Isolation exceptions|P1|Claude, Lead|M1|Review|Check Swift 6 build|
|M3|Framing, cookies, blocked pipes|P0|Codex transport|none|In progress|Test synthetic requests|
|M4|Term checkpoint and docs drift|P0|Codex transport, Lead|none|In progress|Keep 409|
|M5|Debug overrides|P2|Lead|none|Review|Avoid changing live defaults|
|M6|Skipped errors and lint gaps|P1|Lead, Codex CI|H2|In progress|Prioritise writes|
|M7|Missing sanitizer schemes|P1|Codex CI, Lead|none|In progress|Do not change installed identity|
|M8|Binary, evidence and CSS provenance|P2|Lead|none|Review|Preserve referenced assets|
|M9|Escaping, timers and contrast|P1|Codex Web|none|In progress|Check both engines|
|M10|Stale docs and notice omissions|P2|Lead|C5|In progress|Check packaged notices|
|L1|Debug logging and unwraps|P2|Lead|H3|In progress|Preserve diagnostic errors|
|L2|Generated clutter|P2|Lead|H4|Review|Keep historical notes|
|L3|Static asset coverage|P2|Codex Web|H8|In progress|Verify bundle|

### Integration checkpoint

- App build and 1,287 tests (5 skipped, zero failures) at baseline. All 7 witness tests passed. Existing SwiftPM build directory failed signing due to Finder metadata. A fresh scratch directory passed all 21 tests.
- Reviewed Claude’s extraction, isolated UI callbacks and added atomic TTS consumption. Targeted Xcode run passed 118 auth, settings, webhook and snapshot tests. Transport and browser changes now integrated for combined verification.
- Removed 31 identical copies and superseded project, lock and demo files. Archived alternate 2.0 prose outside Pages. CI is local and opt-in for extended jobs.
- UpdateEngine parity review found eight exact matches, three additive package APIs, Steam coding keys and the Apple source. Package verification now passes 22 tests with the app’s SwiftSoup revision and an offline Apple feed.

### Review checkpoint

Integrated through `a6db16ac` plus startup fixes under review. The first independent pass found partial credential commits, token replacement throttling, migration restart gaps and the beta ZIP validation gap. A second pass caught early termination writes, missing mesh identity and unreadable witness handling. The guarded code built and ran 1,316 XCTest cases including five skips without failures. A final passive-start adjustment and additional drills are under verification. Two browser runs each hit a different WebKit timeout. Both failing tests passed on targeted rerun.
