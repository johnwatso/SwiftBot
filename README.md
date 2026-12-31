<p align="center">
  <img src="assets/readme/app-icon.png" width="120" alt="SwiftBot app icon">
</p>

<h1 align="center">SwiftBot</h1>

<p align="center">
  A native macOS Discord bot host and browser dashboard, built for a friends' server.
</p>

<p align="center">
  <a href="https://github.com/johnwatso/SwiftBot/releases/latest"><img src="https://img.shields.io/github/v/release/johnwatso/SwiftBot?label=release&style=flat-square&color=5865F2" alt="Latest release"></a> <img src="https://img.shields.io/badge/macOS-26%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS 26 or later"> <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-555555?style=flat-square&logo=apple&logoColor=white" alt="Apple Silicon"> <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.0"> <a href="https://github.com/johnwatso/SwiftBot/actions/workflows/webui.yml"><img src="https://img.shields.io/github/actions/workflow/status/johnwatso/SwiftBot/webui.yml?label=WebUI%20checks&style=flat-square" alt="WebUI checks"></a> <a href="LICENSE"><img src="https://img.shields.io/github/license/johnwatso/SwiftBot?style=flat-square&color=3b82f6" alt="MIT License"></a>
</p>

<p align="center">
  <a href="https://github.com/johnwatso/SwiftBot/releases/latest">Download for macOS</a> · <a href="https://swiftbot.dev">Website</a> · <a href="https://swiftbot.dev/help/">Setup guides</a> · <a href="https://github.com/johnwatso/SwiftBot/releases">Release notes</a>
</p>

---

## Built for a personal server

SwiftBot started as a self-hosted bot for a Discord server shared by me and my friends. Because it grew out of what a tight-knit voice and gaming group actually wanted day to day, its feature set looks a bit different from a typical public Discord bot.

Alongside slash commands, visual automations, moderation, and welcome flows, SwiftBot ships with things a friend group gets real mileage out of: a shared library for game **Recordings**, an end-of-year **Rewind** that tracks inside-joke words and voice hours, daily **Game Tracker** rank and play-session posts, an emoji and soundboard **Expressions** Vault with member voting, voice-channel TTS (**Announcer**), GPU and game patch alerts (**Patchy**), and optional two-Mac home failover (**SwiftMesh**).

Everything is modular — turn on only the pieces your server wants. SwiftBot runs natively on **Apple silicon Macs with macOS 26 or later**, connects to Discord over the gateway, and serves its WebUI locally or remotely (such as through a Cloudflare Tunnel). The bot keeps running after you close your browser.

---

## Previews

### Admin WebUI

Manage the bot from any browser with Discord OAuth or passkey sign-in. **Overview** shows who is currently in voice channels, recent server events, and weekly activity trends. Press **⌘K** from anywhere to jump between sections, or enable the **Member Portal** so friends can browse clips, watch their Rewind Replay, and submit or vote on server emojis and soundboard clips.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/webui-preview-dark.png">
    <img src="assets/readme/webui-preview-light.png" alt="SwiftBot Admin WebUI Overview showing active voice channels, recent server activity, and weekly trends for voice time, commands, and recordings">
  </picture>
</p>

<details>
  <summary>More WebUI previews — Expressions, Recordings, Rewind, and Game Tracker</summary>

  <h4>Expressions — Emojis &amp; Soundboard Vault</h4>
  <p>Monitor 30-day usage and server slot capacity, archive items to a local Vault, review member submissions and votes, or swap expressions cleanly.</p>
  <p align="center">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="assets/readme/webui-expressions-dark.webp">
      <img src="assets/readme/webui-expressions-light.webp" alt="SwiftBot WebUI Expressions showing server emoji capacity, Vault archive, and 30-day usage counts">
    </picture>
  </p>

  <h4>Recordings — Shared Clip Library (Beta)</h4>
  <p>Point SwiftBot at clip folders to organize highlights by game and who was playing, with artwork and browser playback.</p>
  <p align="center">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="assets/readme/webui-recordings-dark.webp">
      <img src="assets/readme/webui-recordings-light.webp" alt="SwiftBot WebUI Recordings showing recent clips and game cards for THE FINALS, Deep Rock Galactic, Apex Legends, Helldivers 2, and Counter-Strike 2">
    </picture>
  </p>

  <h4>Rewind — Server Year in Review</h4>
  <p>Celebrate your group's year with message and voice totals, busiest days, phrase counters, leaderboards, and individual member Replays.</p>
  <p align="center">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="assets/readme/webui-rewind-dark.webp">
      <img src="assets/readme/webui-rewind-light.webp" alt="SwiftBot WebUI Rewind showing annual message and voice summaries, monthly bar chart, and top server members">
    </picture>
  </p>

  <h4>Game Tracker — Ranked &amp; Play-Session Posts</h4>
  <p>Run daily ranked checks, announce rich-presence play sessions, and preview custom Discord post layouts before sending.</p>
  <p align="center">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="assets/readme/webui-gametracker-dark.webp">
      <img src="assets/readme/webui-gametracker-light.webp" alt="SwiftBot WebUI Game Tracker showing tracked players, SR ranks, automation toggles, and recent rank posts">
    </picture>
  </p>
</details>

### macOS Console

A lightweight native SwiftUI app lives on the Mac hosting your bot. Inspect service health cards (**Discord**, **Web Interface**, **SwiftMesh**, **Cloudflare Tunnel**), run quick actions, review runtime logs, or click **Open Web Interface** to configure your server.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/ui-preview-dark.png">
    <img src="assets/readme/ui-preview-light.png" alt="SwiftBot native macOS console showing uptime, service health cards for Discord, Web Interface, SwiftMesh, and Cloudflare Tunnel, quick actions, and host system details">
  </picture>
</p>

---

## Features

All server configuration lives in the WebUI, organized into five sidebar groups:

| Sidebar group | Feature | What it does |
| --- | --- | --- |
| **Monitor** | **Overview**, **Activity**, **Analytics** | Live voice presence, recent event feed, gateway/REST health, command history, and usage trends. |
| **Discord** | **Commands** | Toggle built-in slash commands, route channels, and control moderation command access. |
| | **Automations** | Visual rule builder (**WHEN → IF → THEN**) with tabs for **Rules**, **Moderation**, **Welcome Flow**, and **Events**. |
| | **Announcer** *(Beta)* | Joins voice channels to announce arrivals and read selected text channels aloud with on-device TTS. |
| | **Expressions** | Manage server emojis and soundboard clips, keep a local Vault backup, import audio/GIFs, and let members submit and vote. |
| **Services** | **Game Tracker** | Daily ranked checks, rich-presence play-session announcements, and customizable Discord embed styles. |
| | **Patchy** | Watch AMD, NVIDIA, Intel, Steam, GitHub, and Apple releases and post update alerts to Discord. |
| | **Sweep** | Schedule automated channel cleanup and message housekeeping. |
| | **Lookup** | Connect game wikis and knowledge sources to Discord lookup commands. |
| **Media** | **Recordings** *(Beta)* | Shared clip library organized by game and player, accessible to admins and members. |
| | **Rewind** | Yearly server stats, inside-joke word counts, Discord summary posts, and per-member Replays. |
| **System** | **SwiftMesh** | Primary/standby failover across two Macs with live topology, health checks, and an independent **Ruru** witness *(Beta)*. |
| | **Settings** | Configure AI replies via on-device **Apple Intelligence**, **Ollama**, or **OpenAI**, plus integrations and server defaults. |

### SwiftBot’s Discord status

Open **Settings → Bot → Discord status** in the WebUI. Choose a situation under **When**, then write one status per line. Select a line to preview it with sample counts. **Try playful lines** replaces all five sets in the draft. You can undo it or cancel before saving.

- **Voice chat** counts distinct people in monitored voice channels. **Busy chat** starts at five messages in one server in a minute by default. Set either threshold from 1 to 100. If both match, SwiftBot uses **Voice and busy chat**.
- **New member** takes priority for 30–600 seconds (default 60). **Quiet** applies when nothing else matches. For a fixed status, turn off all three triggers and write one Quiet line.
- Insert `{voice}` for the voice count, `{people}` for “person” or “people”, and `{messages}` for the busiest server’s message count over the last minute (up to 100, then “100+”). For example, `🎙️ {voice} on air. Who’s eating chips?` updates as people join or leave.
- Each situation holds up to 10 lines of 128 characters each. Lines rotate every 30 seconds, 1 minute, 2 minutes or 5 minutes. When a situation returns it picks up with the next line.

All servers see the same status. SwiftBot checks every 15 seconds and sends only changes. It excludes DMs, webhooks, bots and ignored voice channels. No member names, channel titles or message content are inserted automatically.

### GitHub checks in Patchy

Choose repositories and Discord channels in **Web Interface → Patchy**. For a higher request limit, open **Integrations → Patchy → GitHub** in the macOS console. Create a fine-grained personal access token with **Public repositories (read-only)** and select **Verify and Save**. Patchy can post from any repository the token can read. SwiftBot stores the token in this Mac’s Keychain. Configure each failover Mac separately.

Patchy checks public repositories without a token too. **All branches** checks the first 20 branches returned by GitHub. After the first check, only unfamiliar commit hashes need a separate lookup. Restarting SwiftBot or changing the token clears the in-memory cache.

---

## Getting started

1. [Install SwiftBot](https://swiftbot.dev/help/install/) on an Apple silicon Mac (macOS 26+) that can stay awake while the bot runs.
2. [Create a Discord application](https://swiftbot.dev/help/bot-setup/), paste your bot token into SwiftBot, verify the connection, and invite the bot to a server you manage.
3. Create your local web sign-in during setup, then decide whether to keep the WebUI local or [enable remote access](https://swiftbot.dev/help/web-ui/).
4. In the macOS app, click **Open Web Interface**, sign in, and start turning on features in **Commands** or **Automations**.

> [!NOTE]
> Enable the Discord privileged gateway intents and channel permissions needed by the features you turn on (for example, message content, server members, or voice/expression permissions). Missing intents or permissions can prevent commands, welcome flows, or rule triggers from firing.

One Mac is enough for everyday use. If you want automatic failover between two Macs, see the [SwiftMesh reliability guide](Documentation/SWIFTMESH_RELIABILITY.md) to pair a standby Mac with an independent Ruru ownership witness.

To inspect or edit roles, channel visibility and voice alerts from Terminal or an existing SSH session, see [Temporary management with swiftbotctl](Documentation/TemporaryManagement.md).

### One dashboard address at home and away

Use **Web Interface → Internet Access** to set up a Cloudflare hostname and tunnel. Leave **Public Base URL** empty or set it to the same HTTPS origin. In **Local Network**, turn on **Local Network Access**. The Mac obtains a Let’s Encrypt certificate with the saved Cloudflare token, using temporary DNS challenge records. The tunnel continues to use its private loopback origin.

For SwiftMiner on the same Mac, pair it and register its dashboard hostname on SwiftBot’s tunnel. Enable **SwiftMiner Dashboard** in SwiftBot’s **Local Network** section. Both hostnames now share TCP port 443. Keep SwiftMiner’s local dashboard running on its paired loopback port. The shared hostname uses the dashboard’s existing public sign-in methods. Operator password sign-in stays on local-only addresses.

1. Wait for **Listening** and reserve the displayed private IPv4 address on your router. Free TCP port 443 on this Mac if another service owns it.
2. In your **home DNS only**, set each dashboard’s A record to that address. Keep public IPv6 (AAAA) and HTTPS (type 65) answers out of these local overrides. Leave the public Cloudflare records in place. No router port forwarding is needed.
3. Use **Check DNS** in SwiftBot, then open the same URL from home Wi-Fi and from a mobile connection. A browser with its own DNS resolver may bypass the home override. Check that its remote address matches the Mac at home.

The Cloudflare Tunnel switch can be turned off independently. Resetting Internet Access removes the shared configuration and turns local HTTPS off. Before disabling local access, remove the home DNS overrides so browsers can use the tunnel again.

### HTTPS through a local reverse proxy

1. Under **Web Interface → Local Network**, enable **Reverse Proxy**. SwiftBot releases TCP port 443 and pauses local certificate renewal and SwiftMiner dashboard sharing. The Cloudflare tunnel stays independent. Route SwiftMiner separately through your proxy. Turning this mode off restores the previous local settings.
2. Leave **Public Base URL** blank to reuse the configured hostname, or enter the external HTTPS origin, for example `https://bot.example.com`. Register `https://bot.example.com/auth/discord/callback` as the matching Discord redirect URL. Use a dedicated hostname at the site root.
3. Terminate TLS at the proxy and redirect HTTP to HTTPS there. Forward to `http://127.0.0.1:38888` on the Mac. From OrbStack use `http://host.docker.internal:38888` if it reaches the Mac’s loopback listener. Keep SwiftBot bound to loopback.
4. Overwrite incoming forwarding headers. Set `X-Forwarded-Proto` to the original scheme and `X-Forwarded-Host` to the public hostname including any nonstandard port. Preserve the public Host if possible. Strip client-supplied Cloudflare headers. The proxy must serve only your configured hostname.
5. Enable **Require HTTPS**. Open the external URL and use Discord sign-in. The local operator password stays private. A 403 on the dashboard can indicate a missing HTTPS forwarding header. A 421 indicates a mismatched forwarded hostname.

For a reverse proxy such as Zoraxy, set the upstream health check to `GET /health` and expect HTTP 200. SwiftBot also accepts `HEAD /health`. This checks whether the web server is responding without requiring sign-in or loading the dashboard. Use `GET /live` to check Discord connectivity separately.

---

## Privacy & data

- **Secrets stay in Keychain:** Your Discord bot token, API keys, Cloudflare Tunnel token, WebAuthn passkeys, Discord OAuth tokens, and automation webhook URLs are stored in **macOS Keychain** — never written as plain JSON files.
- **Local app state:** Non-sensitive settings, automation rules, and cached Discord metadata live locally under `~/Library/Application Support/SwiftBot/` (`settings.json`, `automations.json`, `discord-cache.json`).
- **Security reports:** See [SECURITY.md](SECURITY.md) for responsible disclosure instructions.

---

## Updates, support & license

- **Auto-updates:** Sparkle delivers updates via the [stable](https://swiftbot.dev/appcast.xml) and [beta](https://swiftbot.dev/beta/appcast.xml) appcast feeds.
- **Building from source:** See the [development guide](Documentation/DEVELOPMENT.md) for prerequisites, build commands, repository layout, and architecture docs.
- **Issues:** [Open an issue on GitHub](https://github.com/johnwatso/SwiftBot/issues/new) with your SwiftBot and macOS versions, steps to reproduce, and relevant log excerpts. Please scrub bot tokens, credentials, and private server details before posting.
- **License:** SwiftBot is released under the [MIT License](LICENSE). Bundled dependencies are documented in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) (regenerate after dependency changes with `python3 scripts/generate_third_party_notices.py`).
