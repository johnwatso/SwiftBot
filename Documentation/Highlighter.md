# Highlighter in SwiftBot

In the WebUI, open **Services → Integrations** and select the **Highlighter settings** gear beside the connection status. On the Mac running SwiftBot, open **Integrations → Companion Apps → Highlighter**. Select one Discord server and text channel. The features start off and can be enabled independently. **Cancel** discards edits.

## Announce finished reels

1. For Highlighter on the same Mac, keep `http://127.0.0.1:8797`. For a separate server, copy the trusted network address from Highlighter’s **Network access** settings, such as `http://192.168.1.10:8798`. Use a trusted LAN or private VPN. The HTTP listener is unencrypted. SwiftBot accepts a private IPv4 address and port, with no password, path or query.
2. Choose **Check Highlighter**. SwiftBot reads `GET /api/v1/jobs` and reports the number of available exports. The check sends nothing to Discord.
3. Give SwiftBot **View Channel**, **Send Messages** and **Embed Links** in the destination. Turn on **Announce new reels and montages** and save.

SwiftBot checks about once a minute while connected. Enabling alerts, changing servers or moving the destination starts from the save time. Keep both Macs’ clocks in sync. The monitor skips imports, removed reels, unfinished jobs and scans with no eligible plays. It sends up to five alerts per check in completion order and retries from the first failed delivery. The saved completion time and job IDs distinguish exports finished in the same second.

An alert includes the export type, time, short job ID and available gameplay counts. It omits recording paths, titles, server addresses and media. Use [Highlighter Publishing](https://github.com/maxhewett/Highlighter/blob/main/Documentation/Discord.md) for MP4 uploads. If both features target the same channel, expect separate messages.

## Export a quote

Enable SwiftBot commands and slash commands, then turn on **Allow administrators to export quotes** and save. Tell members how quotes from the selected channel may appear in a reel. Leave author credit off for anonymous quotes.

1. As a Discord administrator, select a member’s message in the configured channel and choose **Apps → Export to Highlighter**.
2. Review the cleaned quote. Enter the time in seconds in the original recording, before trimming or speed changes.
3. Submit to receive a private reply with a source link and a [Highlighter MontageComment](https://github.com/maxhewett/Highlighter/blob/main/Sources/SharedModels/Montages.swift). Copy just the JSON object into the chosen clip’s `comments` array in an edit plan.

```json
{"time":42.5,"text":"Nice save!","reactions":[{"symbol":"👏","count":9}]}
```

SwiftBot reads only the selected message again on submission. Grant **Read Message History** and ensure SwiftBot can read message content. If the quote changed, disappeared or became inaccessible, select it again. Quotes exclude bot posts, Discord mentions and web links. Arena displays up to 66 characters, optional author credit and the three most popular supported Unicode reactions. Custom server emoji and counts over 9,999 are excluded.

This is a manual export. Highlighter’s current WebUI has no quote import control. SwiftBot does not change an edit plan, follow later edits or publish a reel. Review the quote before rendering.

## Sync direct replies for weekly reels

In Highlighter, open **Publishing → SwiftBot replies** and generate a pairing key. In SwiftBot’s Highlighter settings, select the same Discord channel as the webhook. In the WebUI, enter the reply address and pairing key, then turn on **Sync direct replies**. In the Mac app, turn on reply sync to reveal the address and key fields. Use `http://127.0.0.1:8797` when both apps run on this Mac, or Highlighter’s HTTPS address across Macs. SwiftBot keeps the key in Keychain on the Mac running the bot. Discord names and avatars are a separate opt-in.

The active primary reads a bounded window of the selected channel while connected. It sends short quotes and aggregate emoji counts for direct replies to confirmed Highlighter webhook posts. Enable nearby messages to suggest normal chat sent within three minutes after a post. Grant View Channel and Read Message History and enable the Message Content intent to read reply text. Current Highlighter versions match eligible replies automatically for weekly reels.

## Control Highlighter from the WebUI or Discord

Administrators can configure both addresses and all Discord options in the WebUI. **Check Highlighter** tests the reel server before saving. The reply address and pairing key are separate from the reel server.

Leave the key blank to keep the existing pairing for the same reply address, Discord server and channel. The WebUI never displays the saved key. If you change the reply address or destination, enter a key for the new pairing to keep sync enabled. You can also pair with sync off.

**Check status**, **Scan folders** and **Build reel** act on the saved pairing. Scan and build require confirmation and command access in Highlighter. The WebUI never retries a write automatically.

In the WebUI, open **Discord → Commands** and search for `/highlighter` or a subcommand such as `/highlighter coach`. The **Infrastructure** row lists the available subcommands. To enable the switch, set up **Sync direct replies** in **Integrations**. Turning off `/highlighter` removes the command from the paired server and leaves reply sync and **Export to Highlighter** unchanged.

In any channel of the paired Discord server, administrators can open `/highlighter menu` to choose a task, select the parent or a connected child by name, and choose from paginated recording or task lists. Direct commands `/highlighter coach`, `/highlighter sample`, `/highlighter reel`, `/highlighter job`, `/highlighter post`, `/highlighter delivery`, and `/highlighter estimate` open their corresponding selectors. Recording and review lists show names, players and dates. A sample asks for start and end seconds before the recording picker. Reel creation offers daily, weekly, monthly and ranked-season periods, or a date range. Use the optional server name or date filters to jump directly to a narrower list.

The coaching workflow offers Apple or Codex and a written review or review with narrated video. Codex reviews of a recording and narrated video need a Highlighter version later than 1.0.27. Earlier versions start a written Apple review instead. Codex builds an offline quote directly from saved HUD evidence and relevant coaching notes, independent of Apple. Select recordings, approve usage when using Codex, then follow review and local narrated-video jobs using Refresh. Open the completed review to preview its summary and practice priorities, share it with the paired channel, or estimate an external review. A completed local clip can offer a visual comparison. External model usage is estimated locally and requires an explicit Approve usage button. Review text posts use SwiftBot’s bot account. Completed parent coaching videos and reels upload using Highlighter’s webhook. Both require an explicit confirmation before posting. Choose completed local reels or reviews from either task server; child reels are combined through parent reel building. An HTTPS pairing can open completed parent items in the Highlighter web player. Discord posts and reply sync use the configured channel. All write actions use Highlighter’s existing command access setting.


## Connection status

**Integrations** shows **Connected** once Highlighter answers SwiftBot. Checks start when the active bot connects to Discord and run independently of recording scans. Reel announcements and reply sync check about once a minute. With only quote export on, SwiftBot checks the reel server once a day and tries again an hour after a failed check. **Check Highlighter** can confirm the saved reel server immediately. Testing a different address leaves the saved connection alone.

**Connected** means Highlighter answered a request and SwiftBot has no outstanding integration warning. SwiftBot does not measure network quality continuously. A slow but successful request can still show green. For jobs and reply sync, each request allows eight seconds without new data and up to 30 seconds overall. If a jobs or reply-target read times out, loses the connection or returns a temporary server error, SwiftBot waits one second and tries once more. It does not repeat an upload or command as part of that retry.

If the problem persists, look under Highlighter in the WebUI or open its settings on the Mac. A timeout means SwiftBot waited too long for data. A rejected pairing means the reply server answered but refused the key. Discord can also prevent a channel read or reel announcement even while Highlighter is reachable. The last successful reply sync stays visible during a failure. A reply with just an attachment or sticker is skipped without a missing-text warning.

Changing credit or nearby-message preferences keeps the last result. A restart, new endpoint, new pairing or different Discord destination needs a fresh check. While the WebUI’s Integrations page is visible, it reads SwiftBot’s latest status every 15 seconds. This pauses while an editor is open.

## SwiftMesh

The server address, channel and delivery progress stay on this Mac. Only a standalone bot or active primary can send alerts or reply. Configure one active monitor per Highlighter library. Separate Macs do not share delivery progress.
