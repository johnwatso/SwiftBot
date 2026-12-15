# Expressions

Open **Discord → Expressions** in the admin WebUI. Pick the destination server first. The **On server** tab reflects Discord. The **Vault** is shared by the bot’s admins across connected servers on this Mac. Treat its media, review queue and schedules as local data when switching Macs.

## Upload files

Pick **Upload emoji** or **Upload sound**, or drop files on the matching library. **Save to Vault** stores a private admin copy. **Add to server** saves the copy first, then publishes it to the selected server. If Discord refuses, check the Vault before uploading again. A full library offers **Swap in**. Review the outgoing item before confirming.

- For sound, use audio or video your browser can decode, up to 64 MB per source file. Drag the selection edges or use the Start and End sliders. Preview plays the selection with the current gain, optional peak normalisation and fades. Only the selected audio leaves the browser. SwiftBot encodes up to 5.2 seconds as mono audio in a stereo Ogg Opus file. The optional icon takes one Unicode emoji.
- For images, adjust the square crop and zoom. Use the small preview to check recognition at chat size. Background removal keys out colours close to the top left pixel. Use GIF for animation. The preview shows the first frame. SwiftBot accepts GIFs up to 740 KB and 180 frames, with a 4096-pixel side limit and a 50-million-pixel total decode limit. It reduces dimensions as needed to fit 256 KB.
- Select up to 100 files. Review each in turn, skip a file or choose **Save remaining to Vault**. The batch keeps the current edit, then uses centre crops or the first 5.2 seconds of each remaining file. A batch never publishes directly. It stops on refusal and keeps the accepted items.

## Let members submit and vote

Enable the member portal, then choose **Submissions → Submission settings** in Expressions. Each server starts with submissions off. An empty role selection allows all members of that server. The limit defaults to three files per person over a rolling 24 hours. It counts reviewed submissions too. The pending queue holds up to 100 files per server.

Eligible members open **Expressions** from the member launcher. While a submission is pending, other eligible members can see its author, preview it and toggle one vote. SwiftBot checks current Discord membership and roles. Members cannot vote for their own files. Only the submitter sees their reviewed status in the member list. Reviewed records older than 30 days are cleared on the next submission.

Admins can edit a submission in **Review**, then approve it to the Vault. Turn on **Publish on approval** to add approved files to Discord too. Rejection deletes the pending media. Discord publication still requires bot permissions, an available slot and an active bot owner.

## Manage the Vault

- Open **Sound versions** from a saved clip’s menu. **Edit as new version** keeps the earlier clip. Add an older version back or review a swap to replace a live version.
- **Consolidate duplicates** compares exact stored bytes and merges favourites and collection membership into the selected copy. Review the listed names. The retained item’s settings win. Linked backups, protected files, scheduled items and saved revisions cannot be removed by consolidation.
- **Suggestions & activity** can pair an infrequently used item with a previously popular Vault item. Rotation requires review.
- Back up the collection’s live items first. **Collections → Manage pack** exports the current expression type as a SwiftBot JSON pack and imports into an existing collection. Use packs of up to 100 items and 72 MB. Treat exports as copies of the media.
- Switch to the destination server and open the collection there to publish across servers. A future time schedules a one-time addition using the listed items. The time follows the browser’s local timezone. The active Mac checks due jobs while connected. A job stops on missing items, refusal or lack of capacity. It never evicts live items. Check the result in **Manage pack** and inspect Discord before trying again after an interruption.

For Discord’s upload rules see the [soundboard API](https://docs.discord.com/developers/resources/soundboard) and [emoji API](https://docs.discord.com/developers/resources/emoji).

## Discover external expressions

On the Mac running SwiftBot, open **Settings → Integrations → Expression Providers**. Select a provider, enable it and choose **Test connection**. Each Mac starts with both providers off. Repeat setup on a future Primary before failover. Disabling a provider revokes discovery results. **Remove key** also deletes its local credential. If the key is no longer accessible, you can still switch the provider off. Existing Vault items remain usable.

In the admin WebUI, refresh **Expressions** and choose **Discover**. Use the current expression type or **All types** when both are configured. Search once, filter by provider or category and choose **Load more** within a source. Related terms work without AI. A new search cancels any pending preview download in the browser. If one source disappears while viewing **All types**, refreshing keeps the remaining provider in view. Searches ignore differences in case and repeated spaces when reusing results.

- Emoji.gg searches run against its catalogue on the Mac and favour close name matches.
- Freesound defaults to **Up to 5.2s**. Choose **Up to 2s** for quick reactions or **Up to 30s · Trim** to cut a longer clip in the editor. Browsing without a search or category favours reaction tags. Within each page SwiftBot favours short clips and matching titles and lowers the rank of loops, stems and ambience.
- **Popular** uses Emoji.gg favourites or Freesound downloads and skips reaction ranking. Neither integration supplies a verified trending feed.

Freesound receives the query, including a prefilled replacement name. Keep private information out of searches.

Choose **Import** to review the file, follow its source link and check permission for the intended edits, server and audience. Supply required credit where the audience can see it. The Vault retains the original title, provider, item ID, author, licence information and link. Discover flags previously imported sources and matching names. Choose **View saved** to find the existing Vault copy or **Edit copy** to create a variation. The Vault search also matches previous names and source credits. Saving the same processed file with the same settings, name and credit reuses its Vault entry. Consolidation keeps distinct credits separate. Provider imports cannot be bundled into export packs. Check the licence again before publishing to another guild.

When the matching slots are full and there is a compatible live item, **Save and swap…** saves the edit to the Vault and opens a choice of items to replace. **Save to Vault** never needs a server slot. If Discord cannot return the soundboard, SwiftBot marks its capacity unavailable and blocks publishing and swaps for sounds. You can still edit and save clips, manage emoji and retry with **Refresh**.

**Swap** offers a Vault selection, **Upload file** and **Discover** when a compatible provider is enabled. Discover starts with the expression name or earlier metadata. For Emoji.gg, SwiftBot selects compatible static or animated results before dividing them into pages. **Suggest search** on unclear names uses the existing naming service, including optional on-device Apple Intelligence. Uploading or importing a replacement first saves it privately. Review both items and the destination, then confirm **Swap & Add**. Cancelling here leaves the new Vault copy and original Discord expression intact. SwiftBot checks the saved media and backs up the outgoing item before removal. If the addition fails after removal, SwiftBot attempts to restore the original. Discord assigns a new ID on recreation. Recovery still requires Discord access and an active host. If recovery fails, use the Vault backup.

### SwiftMesh readiness

On the Primary, **Settings → Integrations → Expression Providers** lists missing provider setup for reporting standbys. Each standby reports only the IDs of providers enabled there with any required key present. The Keychain presence check runs in the background without prompting and is cached for 30 seconds. **Setup unknown** can appear while checking, with older peers or for reports at least a minute old. Run **Test connection** on that Mac to verify credentials and upstream access.

Provider setup has no effect on health, ownership or failover. After takeover, refresh Expressions to see the new host’s providers. Uploads and the new host’s existing Vault items work with all providers off. SwiftMesh does not copy private Vault files between Macs.

### Provider access reviewed 15 December 2026

- [Emoji.gg developer API](https://emoji.gg/developer) provides a limited legacy catalogue without an API key. No numeric quota is published there. SwiftBot uses the documented catalogue and category labels, with a 30-minute in-memory catalogue. It omits unknown categories, the adult category and unrecognised licence codes. Its [terms](https://emoji.gg/terms) restrict competing directories. Keep this private to administrators. The API has no published mapping for its numeric licence codes. Check the individual item page and [licences](https://emoji.gg/licenses). Basic licences exclude commercial use and paid access. Credit requirements vary.
- [Freesound API keys](https://freesound.org/apiv2/apply) are application specific. Enter the **Client secret/Api key** in the native sheet. SwiftBot uses [token authentication](https://freesound.org/docs/api/authentication.html) and [search](https://freesound.org/docs/api/resources_apiv2.html) restricted to CC0 clips of 0.1–30 seconds. It rechecks the licence on each result and uses high-quality MP3 previews. Original files require OAuth and are outside this integration. [Standard limits](https://freesound.org/docs/api/overview.html) are 60 calls per minute and 2,000 per day. The host spaces API calls, caches recent queries for two minutes and backs off on HTTP 429. Review [API terms](https://freesound.org/help/tos_api/) before enabling. Commercial access requires a separate agreement regardless of the clip licence.
- [Voicy](https://api.voicy.network/documentation/index.html) documents a key requested from support. Its [general terms](https://www.voicy.network/terms-and-conditions) restrict modifying downloaded material and extracting audio. No verified grant for this workflow or published numeric quota was established.
- [Myinstants API terms](https://www.myinstants.com/de/api_terms_of_service.html) restrict building or augmenting sound libraries and combining results without approval. No suitable public credential, quota and import arrangement was verified. Neither Voicy nor Myinstants is registered.

### Host boundaries and extension points

The registry in [ExpressionProviders.swift](../Sources/SwiftBot/Services/ExpressionProviders.swift) describes supported capabilities, categories, kind, brand and setup links. A new provider implements the query interface, returns validated metadata and candidates, and registers in the host registry. Review provider terms, add exact HTTPS origin and path rules to the transport, supply local branding and test valid and hostile responses. No provider-specific WebUI search or editor is needed. Bundled marks come from the [Emoji.gg site icon](https://emoji.gg/assets/design/logo-diamond.svg) and [Freesound site icon](https://freesound.org/static/bw-frontend/public/favicons/apple-touch-icon.209c3d3b1a59.png).

Activation flags stay in local preferences. Keys use device-only Keychain storage. The keys never enter BotSettings, SwiftMesh payloads or browser responses. The host accepts only approved HTTPS origins and paths and rejects redirects and compressed responses. It skips malformed entries in an otherwise readable provider response and ignores repeated Emoji.gg IDs. It limits streamed preview data to 740 KB for emoji and 1.5 MB for MP3. It checks every image frame and the canvas against a 2048-pixel side limit and a 50-million-pixel total, and bounds decoded audio separately from file size.

Discord backups and downloads accept only the expected Discord CDN paths with numeric IDs. They follow the same redirect and streaming rules, with limits of 256 KB for emoji and 512 KB for sounds. SwiftBot checks image frames, MP3 decoding and [Ogg page checksums and sequence numbers](https://www.rfc-editor.org/rfc/rfc3533.html#section-6.1) before accepting a backup. A failed backup stops a swap before deletion.

Preview IDs belong to the requesting admin session. Previews expire from the reusable cache after three minutes. Results are valid for up to 15 minutes and may be evicted earlier. Refresh expired results before importing. An expired or revoked ID returns HTTP 410. An open edit remains visible until dismissed or explicitly discarded to refresh Discover. Failed reads have independent retry controls. SwiftBot never automatically retries an import or swap. The CSRF-protected import route records provider and item ID in the admin audit event. Explicitly opening a credit or documentation link visits that site in the browser.
