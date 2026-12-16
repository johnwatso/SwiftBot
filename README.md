<p align="center">
  <img src="assets/readme/app-icon.png" width="120" alt="SwiftBot app icon">
</p>

<h1 align="center">SwiftBot</h1>

<p align="center">
  Host a Discord bot on your Mac and manage it from a browser.
</p>

<p align="center">
  <a href="https://github.com/johnwatso/SwiftBot/releases/latest">Download for macOS</a> ·
  <a href="https://swiftbot.dev/help/">Setup guides</a> ·
  <a href="https://github.com/johnwatso/SwiftBot/releases">Release notes</a>
</p>

SwiftBot runs on **Apple silicon Macs with macOS 26 or later**. The native SwiftUI app connects to Discord and serves the admin WebUI. You can keep the dashboard local or set up remote access. The bot keeps running when you close the browser.

## macOS console

Connect your bot, check service health and review logs on the Mac that runs SwiftBot. Select a service card to open its settings, or choose **Open Web Interface** to manage your server.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/ui-preview-dark.png">
    <img src="assets/readme/ui-preview-light.png" alt="SwiftBot on macOS showing uptime, Discord and Web Interface connections, SwiftMesh, Cloudflare Tunnel and host details">
  </picture>
</p>

## Admin WebUI

Overview shows who's in voice channels, which commands people have run and how activity has changed this week. Press **⌘K** to jump to a section.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/webui-preview-dark.png">
    <img src="assets/readme/webui-preview-light.png" alt="SwiftBot WebUI showing six people in two voice channels, recent server activity and weekly trends for voice time, commands and recordings">
  </picture>
</p>

| Sidebar group | What you can do |
| --- | --- |
| **Monitor** | Check bot health in Overview, inspect events in Activity and compare usage in Analytics. |
| **Discord** | Configure Commands, build rules in Automations, set up Announcer for voice channels and manage emoji and soundboard clips in Expressions. |
| **Services** | Follow player ranks with Game Tracker, post updates with Patchy, schedule channel cleanup with Sweep and connect game wikis to Lookup. |
| **Media** | Browse and play clips in Recordings and review server recaps in Rewind. |
| **System** | Check SwiftMesh status and configure Apple Intelligence replies in Settings. |

In **Automations**, use **Rules** to respond to events such as a member joining a voice channel. The same page has tabs for **Moderation**, **Welcome Flow** and **Events**.

## Get started

1. [Install SwiftBot](https://swiftbot.dev/help/install/) on a Mac that can stay awake while the bot runs.
2. [Create a Discord application](https://swiftbot.dev/help/bot-setup/) and enable the gateway intents your features need. Paste the bot token into SwiftBot, verify it and invite the bot to a server you manage.
3. Create your local web sign-in during setup. Choose whether to keep the dashboard local or [configure remote access](https://swiftbot.dev/help/web-ui/).
4. In the Mac app, choose **Overview → Open Web Interface** and sign in. Start with **Commands** or **Automations**.

One Mac is enough. For automatic failover, [set up SwiftMesh](Documentation/SWIFTMESH_RELIABILITY.md) with a standby Mac. New deployments use an independent Ruru service to decide which Mac can send messages to Discord.

## Data and credentials

SwiftBot stores the bot token and other credentials in macOS Keychain. Settings, automation rules and cached Discord metadata live in `~/Library/Application Support/SwiftBot/` as `settings.json`, `automations.json` and `discord-cache.json`.

## Development

Open `SwiftBot.xcodeproj` in Xcode and select the **SwiftBot** scheme. The project is generated from `project.yml` with XcodeGen.

| Directory | Contents |
| --- | --- |
| [SwiftBot](Sources/SwiftBot/) | SwiftUI console, Discord runtime, admin server and SwiftMesh |
| [admin](Sources/SwiftBot/Resources/admin/) | WebUI for administrators and members |
| [UpdateEngine](Sources/UpdateEngine/) | Swift package for Patchy update checks |
| [SwiftBotTests](Tests/SwiftBotTests/) | App tests |
| [AdminPreview](Tools/AdminPreview/) | Local WebUI preview with sample data and browser tests |
| [public](Website/public/) | Website, help guides and beta appcast |
| [docs](docs/) | Stable appcast and release notes published by ShipHook |

See the [architecture overview](Documentation/ARCHITECTURE.md), [WebUI design guide](Documentation/WEBUI_DESIGN.md) and [AI guide](Documentation/AI_GUIDE.md).

## Support and updates

[Report an issue](https://github.com/johnwatso/SwiftBot/issues/new) with your SwiftBot and macOS versions, steps to reproduce the problem and relevant log excerpts. Remove tokens, credentials and private server details before posting.

Sparkle delivers updates through the [stable](https://johnwatso.github.io/SwiftBot/appcast.xml) and [beta](https://johnwatso.github.io/SwiftBot/beta/appcast.xml) feeds.

## License

SwiftBot is available under the [MIT license](LICENSE). Bundled dependencies are listed in [Third-party notices](THIRD-PARTY-NOTICES.md). After changing a dependency, regenerate the notices with `python3 scripts/generate_third_party_notices.py`.
