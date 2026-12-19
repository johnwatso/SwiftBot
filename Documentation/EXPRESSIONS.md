# Expressions

Open **Discord → Expressions** in the admin WebUI. Pick the destination server first. The **On server** tab reflects Discord. The **Vault** is shared by the bot’s admins across connected servers on this Mac. Treat its media, review queue and schedules as local data when switching Macs.

## Find and preview

Choose **Emojis** or **Soundboard**. Each space indicator shows used slots and the number still free on the selected server. On narrow screens swipe the tabs or open **More** to reach Collections, Submissions and Discover. When submissions await review, the menu shows the pending count. **Archived** opens the Vault with only items missing from that server. Clear the filter to see all saved copies.

- Search by name or paste an emoji like `:party_parrot:`. Combine **Filters** to find, for example, animated emojis without a backup. **Show SwiftBot** includes bot-managed items.
- Choose **Try in chat** to compare the visible emojis in one sample message and as reactions. The arrows keep your text in place. The message stays in the browser. Sound previews play locally too.
- Choose **Grid** for larger previews or **List** to compare usage, backups and uploaders. Sort by recent use, 30-day usage, name, backup status, emoji type or sound duration. SwiftBot remembers the layout for your account in this browser across the two libraries and their Vaults.
- **Back up all** covers both emojis and sounds. It keeps the originals on Discord. **Move to Vault** saves a copy and removes the original from Discord after confirmation.

## Manage a selection

Select an item or use the checkbox above the results. The library initially shows up to 48 matches. **Select visible** selects the loaded items you can manage. **Select all matches** expands the rest so you can inspect them before applying an action. A new search can hide selected items. Actions remain unavailable until you clear the filter or choose **Keep visible only**.

A collection groups live and archived assets without copying them. The Vault holds saved originals, including backups that are still on Discord. Use **Archived** to show only items missing from the selected server. Deleting a backup leaves any live copy in place.

## Review recommendations

Open **Recommendations** (**Review** on phones) to see why each item was suggested. You can request names for a single item, back it up, or review an archive or swap. Name suggestions run on this Mac and use Apple Intelligence when available. You can edit a proposed name before applying it. Moves, swaps and renames require an explicit decision.

Low activity means at most two recorded uses in 30 days. A swap suggestion compares that period with an archived item's historical total. Favourites, protected items and SwiftBot-managed items are excluded from automatic choices of what to move out. A swap keeps the original in the Vault and reuses one compatible slot. Swapping back assigns another Discord ID.

**Dismiss** in Recommendations hides that suggestion for your account in this browser. **Show dismissed** restores dismissed suggestions for this server and expression type. Dismissing a proposed name inside the rename editor still saves the existing shared decision on the bot.

## Soundboard tracking

The Soundboard summary shows the voice channel SwiftBot is in, or why tracking is paused. [Discord sends sound effects](https://docs.discord.com/developers/events/gateway-events#voice-channel-effect-send) only from that channel. Local previews do not count. Zero recorded plays can mean SwiftBot was elsewhere.

While the server or Vault sound library is visible, the browser checks the local play counts every five seconds. Restoring a clip keeps plays linked across its Discord IDs on this server. A manual refresh reloads the full Discord inventory.

## Upload files

Pick **Upload emoji** or **Upload sound**, or drop files on the matching library. **Save to Vault** stores a private admin copy. **Add to server** saves the copy first, then publishes it to the selected server. If Discord refuses, check the Vault before uploading again. A full library offers **Swap in**. Review the outgoing item before confirming.

- For sound, use audio or video your browser can decode, up to 64 MB per source file. The optional icon accepts one Unicode emoji. Only the selected audio leaves the browser. SwiftBot encodes up to 5.2 seconds as mono audio in a stereo Ogg Opus file.
- For images, zoom and drag the crop or use the position sliders. Check the message and reaction previews. **Reset crop** restores the centred framing. Background removal keys out colours close to the top left pixel. Use GIF for animation. The preview shows the first frame. SwiftBot accepts GIFs up to 740 KB and 180 frames, with a 4096-pixel side limit and a 50-million-pixel total decode limit. It reduces dimensions as needed to fit 256 KB.
- Select up to 100 files. Review each in turn, skip a file or choose **Save remaining to Vault**. The batch keeps the current edit, then uses centre crops or the first 5.2 seconds of each remaining file. A batch never publishes directly. It stops on refusal and keeps the accepted items.

### Edit a sound

1. **Choose the interval.** Drag the waveform edges or enter **Start** and **End** in seconds. A comma or a point works as the decimal separator. Enter applies the value. Up and Down step by 0.01 seconds, or 0.1 with Shift. If a change would exceed 5.2 seconds, the other boundary moves and the editor explains the change.
2. **Move without resizing.** The full timeline stays visible. Drag the selection or use **Move selection** below the waveform when the clip covers only part of the source. Arrow keys move it by 0.01 seconds, or 0.1 with Shift. **Smart Trim** skips quiet edges and favours sustained sound over isolated spikes. **Reset** restores the first 5.2 seconds or the whole shorter clip, keeping the name, emoji and audio adjustments.
3. **Compare playback.** Focus the waveform and press Space to play or pause. Left and Right seek within the selection. Option or Alt with Left or Right adjusts the end. **Raw** plays the selection without adjustments. **Edited** includes volume, optional peak normalisation and fades. Each fade is limited to half the selection. **Final soundboard preview** plays the edited clip from its start. Saving always uses the edit.
4. **Check the destination.** The footer names the server. **Save to Vault** keeps a private copy for admins. **Add to server** also publishes it on Discord. If you skip or replace a sound after editing it, confirm before discarding the changes. Dropping a file the browser cannot decode leaves your draft intact.

## Let members submit and vote

Enable the member portal, then choose **Submissions → Submission settings** in Expressions. Each server starts with submissions off. An empty role selection allows all members of that server. The limit defaults to three files per person over a rolling 24 hours. It counts reviewed submissions too. The pending queue holds up to 100 files per server.

Eligible members open **Expressions** from the member launcher. While a submission is pending, other eligible members can see its author, preview it and toggle one vote. SwiftBot checks current Discord membership and roles. Members cannot vote for their own files. Only the submitter sees their reviewed status in the member list. Reviewed records older than 30 days are cleared on the next submission.

Admins can edit a submission in **Review**, then approve it to the Vault. Turn on **Publish on approval** to add approved files to Discord too. Rejection deletes the pending media. Discord publication still requires bot permissions, an available slot and an active bot owner.

## Manage the Vault

- **Name & volume** changes a live sound on Discord. To trim it, open **Versions** on its Vault copy and choose **Edit as new version**. **Save new version** keeps the earlier clip and leaves the live sound unchanged. Add an older version back or review a swap to replace a live version.
- **Consolidate duplicates** compares exact stored bytes and merges favourites and collection membership into the selected copy. Review the listed names. The retained item’s settings win. Linked backups, protected files, scheduled items and saved revisions cannot be removed by consolidation.
- **Suggestions & activity** can pair an infrequently used item with a previously popular Vault item. Rotation requires review.
- Back up the collection’s live items first. **Collections → Manage pack** exports the current expression type as a SwiftBot JSON pack and imports into an existing collection. Use packs of up to 100 items and 72 MB. Treat exports as copies of the media.
- Switch to the destination server and open the collection there to publish across servers. A future time schedules a one-time addition using the listed items. The time follows the browser’s local timezone. The active Mac checks due jobs while connected. A job stops on missing items, refusal or lack of capacity. It never evicts live items. Check the result in **Manage pack** and inspect Discord before trying again after an interruption.

For Discord’s upload rules see the [soundboard API](https://docs.discord.com/developers/resources/soundboard) and [emoji API](https://docs.discord.com/developers/resources/emoji).

## Discover external expressions

On the Mac running SwiftBot, open **Settings → Integrations → Expression Providers**. Select a provider, enable it and choose **Test connection**. Each Mac starts with both providers off. Repeat setup on a future Primary before failover. Disabling a provider revokes discovery results. Neither provider requires a key. Existing Vault items remain usable.

In the admin WebUI, refresh **Expressions** and choose **Discover**. Choose **Emojis** or **Soundboard**. Myinstants results stay separate from other sources. Enter a search and choose **Load more** within a source. Related terms work without AI. A new search cancels any pending preview download in the browser. Searches ignore differences in case and repeated spaces when reusing results.

- **Emoji.gg** searches names, slugs and categories on the Mac. Unfiltered tag searches also check current public Emoji.gg pages. **Popular** sorts catalogue results by favourites and requests the site's download ranking for live matches. Category filters use the local catalogue because public results lack category IDs.
- **Soundboard → Discover** shows US trending sounds from Myinstants. Pick a category to browse it, or type a site-wide search like `oof` or `vine boom`. Selecting a category clears the search and typing clears the category. Scroll toward the end to load more clips automatically, or use **Load more**. SwiftBot reuses sound result pages for ten minutes. If a request hits a limit, the current list stays available while **Retry** counts down. Preview a clip before importing. The site does not supply duration in search results. Open the editor to see the waveform and trim a clip to Discord’s limit.

The selected provider receives search terms, including prefilled replacement names. Keep private information out of searches. Public page formats can change. The local emoji catalogue still works if a tag page is unavailable.

Choose **Import** to review the file, follow its source link and check permission for the intended edits, server and audience. Supply required credit where the audience can see it. The Vault retains the original title, provider, item ID, author, licence information and link. Discover flags previously imported sources and matching names. Choose **View saved** to find the existing Vault copy or **Edit copy** to create a variation. The Vault search also matches previous names and source credits. Saving the same processed file with the same settings, name and credit reuses its Vault entry. Consolidation keeps distinct credits separate. Provider imports cannot be bundled into export packs. Check the licence again before publishing to another guild.

When the matching slots are full and there is a compatible live item, **Save and swap…** saves the edit to the Vault and opens a choice of items to replace. **Save to Vault** never needs a server slot. If Discord cannot return the soundboard, SwiftBot marks its capacity unavailable and blocks publishing and swaps for sounds. You can still edit and save clips, manage emoji and retry with **Refresh**.

**Swap** offers a Vault selection, **Upload file** and **Discover** when a compatible provider is enabled. Discover starts with the expression name or earlier metadata. For Emoji.gg, SwiftBot selects compatible static or animated results before dividing them into pages. **Suggest search** on unclear names uses the existing naming service, including optional on-device Apple Intelligence. Uploading or importing a replacement first saves it privately. Review both items and the destination, then confirm **Swap & Add**. Cancelling here leaves the new Vault copy and original Discord expression intact. SwiftBot checks the saved media and backs up the outgoing item before removal. If the addition fails after removal, SwiftBot attempts to restore the original. Discord assigns a new ID on recreation. Recovery still requires Discord access and an active host. If recovery fails, use the Vault backup.

### SwiftMesh readiness

On the Primary, **Settings → Integrations → Expression Providers** lists missing provider setup for reporting standbys. Each standby reports only the IDs of providers enabled there with any required key present. The Keychain presence check runs in the background without prompting and is cached for 30 seconds. **Setup unknown** can appear while checking, with older peers or for reports at least a minute old. Run **Test connection** on that Mac to verify credentials and upstream access.

Provider setup has no effect on health, ownership or failover. After takeover, refresh Expressions to see the new host’s providers. Uploads and the new host’s existing Vault items work with all providers off. SwiftMesh does not copy private Vault files between Macs.

### Provider access reviewed 17 December 2026

- [Emoji.gg developer API](https://emoji.gg/developer) provides a limited legacy catalogue without an API key. No numeric quota is published there. SwiftBot uses the documented catalogue and category labels, with a 30-minute in-memory catalogue. The legacy catalogue omits unknown categories, the adult category and unrecognised licence codes. Public search cards do not include these fields. Live matches link directly to the item for review. Its [terms](https://emoji.gg/terms) restrict competing directories. Keep this private to administrators. The API has no published mapping for its numeric licence codes. Check the individual item page and [licences](https://emoji.gg/licenses). Basic licences exclude commercial use and paid access. Credit requirements vary.
- [Voicy](https://api.voicy.network/documentation/index.html) documents a key requested from support. Its [general terms](https://www.voicy.network/terms-and-conditions) restrict modifying downloaded material and extracting audio. No verified grant for this workflow or published numeric quota was established.
- The unofficial [Myinstants](https://www.myinstants.com/en/index/us/) integration reads public sound button pages on demand. It has no bulk download, indexing or API credentials. Search results link to the original button. Permission to reuse audio is not implied. Review [Myinstants’ terms](https://www.myinstants.com/en/api_terms_of_service.html), including restrictions on sound libraries and combining provider results, before enabling. Only import individual clips you are authorized to use.

### Host boundaries and extension points

The registry in [ExpressionProviders.swift](../Sources/SwiftBot/Services/ExpressionProviders.swift) describes supported capabilities, categories, kind, brand and setup links. A new provider implements the query interface, returns validated metadata and candidates, and registers in the host registry. Review provider terms, add exact HTTPS origin and path rules to the transport, supply local branding and test valid and hostile responses. No provider-specific WebUI search or editor is needed. Bundled marks come from the [Emoji.gg site icon](https://emoji.gg/assets/design/logo-diamond.svg) and [Myinstants site icon](https://www.myinstants.com/media/favicon-96x96.png).

Activation flags stay in local preferences. Keys use device-only Keychain storage. The keys never enter BotSettings, SwiftMesh payloads or browser responses. The host accepts only approved HTTPS origins and paths and rejects redirects and compressed responses. It skips malformed entries in an otherwise readable provider response and ignores repeated Emoji.gg IDs. It limits streamed preview data to 740 KB for emoji and 1.5 MB for MP3 and AAC in M4A. It checks every image frame and the canvas against a 2048-pixel side limit and a 50-million-pixel total, and bounds decoded audio separately from file size.

Discord backups and downloads accept only the expected Discord CDN paths with numeric IDs. They follow the same redirect and streaming rules, with limits of 256 KB for emoji and 512 KB for sounds. SwiftBot checks image frames, MP3 decoding and [Ogg page checksums and sequence numbers](https://www.rfc-editor.org/rfc/rfc3533.html#section-6.1) before accepting a backup. A failed backup stops a swap before deletion.

Preview IDs belong to the requesting admin session. Previews expire from the reusable cache after three minutes. Results are valid for up to 15 minutes and may be evicted earlier. Refresh expired results before importing. An expired or revoked ID returns HTTP 410. An open edit remains visible until dismissed or explicitly discarded to refresh Discover. Failed reads have independent retry controls. SwiftBot never automatically retries an import or swap. The CSRF-protected import route records provider and item ID in the admin audit event. Explicitly opening a credit or documentation link visits that site in the browser.
