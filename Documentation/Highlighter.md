# Highlighter in SwiftBot

Open **Integrations → Companion Apps → Highlighter** on the Mac running SwiftBot. Select one Discord server and text channel. The features start off and can be enabled independently. **Cancel** discards edits.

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

In Highlighter, open **Publishing → SwiftBot replies** and generate a pairing key. In SwiftBot’s Highlighter settings, select the same Discord channel, turn on **Sync direct replies to Highlighter posts**, and paste the key. Use `http://127.0.0.1:8797` when both apps run on this Mac, or Highlighter’s HTTPS address across Macs. SwiftBot keeps the key in this Mac’s Keychain. Discord names and avatars are a separate opt-in.

The active primary reads a bounded window of the selected channel while connected. It sends short quotes and aggregate emoji counts for direct replies to confirmed Highlighter webhook posts. Enable nearby messages to suggest normal chat sent within three minutes after a post. Grant View Channel and Read Message History and enable the Message Content intent to read reply text. Current Highlighter versions match eligible replies automatically for weekly reels.

## Control Highlighter from the WebUI or Discord

In the WebUI, open **Services → Integrations → Highlighter → Configure**. Administrators can select a Discord server and text channel, announce reels, allow quote exports and choose whether to include names. Pairing and server addresses stay on the Mac.

Once paired, administrators can enable reply sync and Discord commands together, include nearby messages and opt in to names and avatars. Changing the destination pauses sync until the new channel is paired on the Mac. **Check status**, **Scan folders** and **Build reel** act on the saved pairing. Scan and build require confirmation and command access in Highlighter. The WebUI never retries a write automatically.

In the paired text channel, Discord administrators can run `/highlighter status`, `/highlighter scan`, or `/highlighter reel`. Responses are private. The scan and reel actions require command access in Highlighter’s Publishing settings. The reel action queues a build for the latest completed session and leaves uploading to Highlighter’s existing publishing controls.

## SwiftMesh

The server address, channel and delivery progress stay on this Mac. Only a standalone bot or active primary can send alerts or reply. Configure one active monitor per Highlighter library. Separate Macs do not share delivery progress.
