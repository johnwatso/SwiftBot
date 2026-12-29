# Sweep

Use Sweep for a channel with a retention policy you can explain to its members. A busy announcement channel can be perfectly healthy. Sweep looks for repeated text or a narrow sequence of numbered status posts. It leaves decisions about the value of older releases and announcements to administrators.

## Start with a channel

1. Choose **Scan channels**. The Primary checks recent text-channel activity locally. Follow progress or cancel from the same button. The scan makes no Discord changes.
2. In **Analysis**, check the sample, source mix, engagement, overlapping coverage and scan time. Select a channel to review its rules and recent results or rescan it. A failed read, no visible messages and no recommendation are different outcomes. Discord can return an empty history when messages are unavailable.
3. In **Channels**, open **Review** on a recommendation or use **New Rule**. Recommendations retain their server, channel, source and pattern. Start a custom rule if you want a different scope. Dismiss hides that source and pattern for 30 days. Recommendations expire after 24 hours.
4. Use **Simulate** to inspect examples without saving. **Review & save** also fetches a fresh sample. Go back to adjust the draft or save from that report. A simulation expires after five minutes. New rules default to **Simulation only**. Scheduled simulations record results without deleting or publishing. Turn that option off and confirm activation to permit live runs.
5. **Run** uses the saved rule and leaves the next scheduled run in place. With **Simulation only** enabled, Sweep records the simulation and asks **Run live once?** Choose **Cancel** to keep just the simulation. Confirming runs the rule live once and leaves **Simulation only** enabled. Check the server, channel, source, candidate count and any notice update before confirming. Cancel is initially focused. Sweep reads again and stops if the deletion IDs have changed. Scheduled live runs plan afresh without prompting each time. Discord deletions are permanent.

**Pause All** suspends cleanup and scheduled analysis. An administrator can pause one server with `/sweep pause` and resume it with `/sweep resume`. The global pause takes precedence. A paused rule can be reviewed and reactivated in the editor. The slash command also supports status and preview. The old run-all command points to the WebUI so an administrator can see the specific action and give confirmation.

## Set up daily cleanup

**Enabled** means a rule is available to run. **Manual only** waits for you to choose Run. **Simulation only** counts matches without deleting them, even on a schedule. Running live once leaves both settings unchanged. Daily analysis only looks for suggestions.

For a channel that previously used a manual clear, open the saved rule and choose **Set up daily bot cleanup** under Schedule. You can also choose **New Rule → Daily bot cleanup** and select a channel. This creates a separate draft that checks bot and webhook posts at 4 am on the bot’s local clock. It considers posts at least 24 hours old. The original clear stays manual.

Use **Review & save → Save simulation** to record daily counts. Inspect History for the intended channel, age and protected posts. To allow automatic deletions, edit the daily rule, turn off **Simulation only**, review a fresh sample and confirm activation. Check server and global pauses if the schedule still shows no runs.

## What a task does

Every plan considers at most the latest 300 messages, newest first. Date ties use the Discord message ID. Choose a source and optionally a literal, case-sensitive text prefix. Author IDs exclude webhooks. Webhooks use their own Discord IDs even when two display names are identical.

| Task | Decision |
| --- | --- |
| Remove duplicates | Keep one newest eligible copy per source and exact raw text. Short human messages under 15 trimmed characters cannot establish duplicates. |
| Keep only the newest | Keep N eligible matches **across the selected scope**. Use separate tasks for separate sources or products. |
| Trim old messages | Delete eligible matches at or beyond the specified age in hours. |
| Expire and deduplicate bot posts | Remove exact bot and webhook repeats and expire matching automated posts, including the last copy if older than the limit. |
| Daily digest | A live digest uses the existing on-device Apple Intelligence service when available. It cannot authorise cleanup. |
| Clear temporary channel | A separate, manual-only task with a channel confirmation and one capped batch. Repeat only after a new review. |

Tasks run in order. A protection, Keep Latest decision, digest or deletion consumes the message. An unexpired or unique message can still match a later task. The cap applies once across tasks. It can be set from 1 to 300 and defaults to 200. Old thread-archive tasks must be replaced. SwiftBot had no Sweep thread-archive executor.

Pins, reactions, attachments, embeds, replies and parents referenced in the sample, special messages, unavailable text, managed announcements and a minimum age of five minutes are protected. Protected posts never justify deleting another copy. A scoped match can be narrower than the set of all protected posts in the channel.

For example, a webhook publishing `ShipHook SwiftBot build #1` through `#42` can yield at most 41 deletions when keeping one. The webhook ID and entire text before the final integer are part of the rule. Another project, another sender, a reply or a different suffix cannot become part of that series. Two protected matches leave at most 39 candidates. A cap of 20 leaves 19 deferred. Deferred messages stay in Discord and are reconsidered only if still visible in a later sample.

## Analysis and reporting

Daily analysis is optional. Each five-minute scheduling opportunity takes up to five due channels, prioritising the oldest checks. The Primary spaces paginated reads and channel requests. A manual scan can check all available text channels. Voice channel chats remain selectable in the editor. Labels such as software announcements, command activity and status updates describe the sample and never widen a rule. High bot volume alone is insufficient. Sweep favours exact automated repeats over numbered status updates and repeated human text. It requires at least eight eligible redundant messages, keeps one recommendation per channel and suppresses conflicts with existing enabled coverage.

**History** holds up to 50 recent runs on this Mac. The daily total covers those retained runs. Simulations list candidates. Live reports count successful Discord requests, including the IDs in accepted bulk batches. Discord does not provide individual receipts for every ID in a batch. Unconfirmed includes failures and work stopped before dispatch. A failed response cannot prove that an in-flight operation had no effect. Group counts explain the plan, including protected and deferred messages. New history and scan estimates omit raw message examples. A requested local digest can remain in history. Scans retain aggregate observations, source identifiers and the literal series stem or a digest of repeated text.

## Upgrade and failover

Version 1 policies keep their settings, notices and Weekly Voice MVP metadata. Cleanup is held for review because the sample window, scope and protections changed. Check each source and retention count before saving. Old Keep Latest rules need an explicit source selection. Old scheduled clears require manual review and cannot resume on a schedule. Legacy suggestions without a target are discarded. Existing enabled live Weekly Voice MVP schedules are independent of this cleanup hold. Simulation mode suppresses scheduled posts. **Send test MVP** is a separate, explicit live action.

Use matching versions across SwiftMesh. The v2 snapshot stores scoped rules separately and leaves the old executable list empty to prevent an older reader ignoring scope. The normal Primary pull shares configuration, pauses, dismissals and automatic analysis. History, observations, suggestions and short-lived approvals stay local. A standby that takes over must refresh its own observations. Recheck the replica before a planned handover. The read-only Standby page has no Sweep controls.

## Visual verification

The [desktop comparison](WebUI-Audit/evidence/sweep/sweep-1440.webp) and [phone comparison](WebUI-Audit/evidence/sweep/sweep-390.webp) show the original and updated AdminPreview fixture in both appearances. The [rule editor](WebUI-Audit/evidence/sweep/sweep-editor-1440.webp) uses the shared dialog. WebKit captures cover [iPad landscape](WebUI-Audit/evidence/sweep/view1194.webp), [portrait](WebUI-Audit/evidence/sweep/analysis834.webp), [phone review](WebUI-Audit/evidence/sweep/edit390.webp), [simulation](WebUI-Audit/evidence/sweep/preview390.webp), [live confirmation](WebUI-Audit/evidence/sweep/live.webp), [empty](WebUI-Audit/evidence/sweep/empty.webp), [scanning](WebUI-Audit/evidence/sweep/scanning.webp), [read failure](WebUI-Audit/evidence/sweep/failure.webp), [history](WebUI-Audit/evidence/sweep/history.webp) and [Standby](WebUI-Audit/evidence/sweep/standby.webp). All use synthetic data.
