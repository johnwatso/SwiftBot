# Highlighter in SwiftBot

Open **Integrations → Companion Apps → Highlighter** on the Mac running SwiftBot. Select one Discord server and text channel. Both features start off and can be enabled independently. **Cancel** discards edits.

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

## SwiftMesh

The server address, channel and delivery progress stay on this Mac. Only a standalone bot or active primary can send alerts or reply. Configure one active monitor per Highlighter library. Separate Macs do not share delivery progress.
