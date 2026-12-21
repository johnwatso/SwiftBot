# SwiftMesh with a WebUI as the main interface

SwiftMesh keeps one active Discord bot, a preferred Primary Mac, and a paired Failover Mac that can also compute work. Both Macs run the WebUI, with their own public addresses. The backup WebUI provides status while passive and becomes writable when that Mac owns the bot. Companion apps remain on their original host.

## Pairing and addresses

For a new deployment, create a managed service on the configured Primary. On the backup Mac select **Join as Backup**. The active Primary's administrator completes the request through **SwiftMesh → Add Backup** in its WebUI. The Ruru operator approves the specific Mac. The remote operator needs neither the Ruru console nor a Discord token. Both nodes still need a network route to the authority. See [the pairing workflow](RURU_PAIRING_CODE.md#adding-a-backup-through-the-primary).

A paired backup opens the read-only console immediately. Verify sync and takeover readiness separately. Each Mac has a unique service credential. An approved backup receives the bot configuration and Discord credentials from the active Mac through encrypted sync.

### Migrating an existing peer-only pair

Existing peer-only meshes are labelled **legacy peer** and continue to run so
they can be migrated without a forced outage. Set up one independent Ruru
service, connect the current Primary through **SwiftMesh → Ruru**, then create
an invitation for the same managed service and enroll the backup under its own identity. Confirm that both nodes report Ruru ready and complete a
sync before relying on automatic takeover. A legacy mesh can be changed between
its existing roles, but once returned to Standalone, creating a new mesh requires
Ruru configuration first.

The addresses below concern each Mac's own WebUI and remote handover/access;
they are not additional forms in the backup pairing flow.

1. Configure the preferred Primary normally. Enable its WebUI and public address, for example `https://swiftbot.example.com`.
2. Configure the backup Mac's WebUI with its own address, for example `https://swiftbot2.example.com`, and a separate Cloudflare tunnel. A backup tunnel carries only that Mac's local services.
3. Use **Add Backup** in the active Primary's WebUI. Protect the request checks and encrypted reply during enrollment.
4. Verify both identities in the service. The backup keeps its private keys and its own Ruru credential in Keychain. The Primary retains its own local website and OAuth secrets.
5. Register the OAuth callbacks for both hostnames in the same Discord application. Use each WebUI's displayed callback path; the default is `/auth/discord/callback`. Discord associates the redirect with the registered application URL. [Discord OAuth2 reference](https://docs.discord.com/developers/topics/oauth2).
6. Confirm a shared-state sync before relying on the Failover. Promotion checks for an imported configuration, loaded automations, a Discord token, and the node's credential approval.

A Cloudflare **API token** provisions or changes tunnels and DNS. A **tunnel token** runs a particular existing tunnel. SwiftBot's built-in provisioning UI needs an API token on the Mac where provisioning takes place. It remains local and is never replicated. Alternatively, the account owner can provision a dedicated backup tunnel externally and run its connector on the backup Mac using that tunnel's token. A remotely managed tunnel only needs its tunnel token to run. [Cloudflare tunnel tokens](https://developers.cloudflare.com/tunnel/reference/tunnel-tokens/).

Do not give the Failover the Primary's tunnel token. A second connector to that tunnel would also receive routes for companion services that only exist on the Primary Mac. Each Mac keeps its tunnel token, hostname, DNS account information, recording locations, local password, browser sessions, and passkeys.

Public HTTPS URLs use port 443. Bare LAN/private-overlay hostnames use the configured mesh port. Followers can pull shared configuration, history, and tasks through the Primary's WebUI address; computation does not require inbound access to the worker. If an external Cloudflare Access policy protects the hostname, mesh requests must also be allowed by that policy; an interactive browser login cannot satisfy the mesh client.

## Takeover and return

The Failover checks the active node's authenticated mesh health, including the intended bot state and Discord connectivity. Three missed checks start confirmation and a final best-effort resync before promotion. An alive Primary with broken Discord can instead transfer ownership through the same coordinated protocol. A deliberate pause reported by a reachable owner is respected.

The configured role is a preference; the elected runtime role controls output, replication, and write access. Saving preferences cannot reset a promoted Failover to Standby or re-enable a returning Primary prematurely. Leadership terms never decrease, including during re-pairing. The local recovery checkpoint records the last known Primary address, paired peers, witness requirement and term. On restart the term fences stale notifications. Stored addresses do not elect an owner. Managed nodes rely on Ruru, and a legacy peer-only deployment cannot guarantee exclusive ownership during a partition.

A leader change or higher registration term is saved atomically before acceptance. A stale leader notification or stale worker-registry or conversation sync gets HTTP 409. A failed checkpoint write returns HTTP 503 for a leader notification, leaving the same term eligible for a fresh signed request. A handback commit also requires a durable checkpoint before the old owner relinquishes its role. If the checkpoint exists but cannot be read at startup, SwiftBot preserves it and blocks takeover. Restore access or recover a valid checkpoint before restarting SwiftBot.

If startup reports a missing `swiftmesh-config.json` with a retained mesh secret, restore **this Mac’s own** known-good role file. The placeholder standalone role in shared settings cannot identify an old standby. Legacy files with an explicit mesh role can still seed the dedicated file. Keep the node stopped while repairing local state. Never copy another Mac’s enrollment or Ruru token.

A denied enrollment or witness read closes output and disables acquisition. Restore Keychain access, then retry Start. If the settings screen reports a load failure, restore the affected file or access and reopen SwiftBot. Quitting before configuration loads or while an imported snapshot needs reloading skips the unsafe flush. A failed drain leaves an outstanding grant to expire. Check ownership and the last durable term before retrying a handback.

Automatic return to the preferred Primary is enabled by default. It waits for 60 seconds of stable health, or the longer window configured in SwiftMesh. Return works as follows:

1. The returning Primary requests a transfer from the active owner.
2. The active owner freezes WebUI mutations and bot output, drains admitted automation effects, pauses monitoring, and saves shared state.
3. The returning node imports the frozen configuration and credentials, pages conversation history, and checks configuration again.
4. The active owner closes its Discord gateway and relinquishes leadership before acknowledging the commit.
5. The returning Primary acquires ownership, opens Discord, and resumes saved automation runs.

Failed catchup aborts the transfer and resumes the current owner. An unconfirmed commit leaves the requesting node passive. The transfer times out after 90 seconds if it has not committed. Handover-test expiry does not blindly drop the remaining owner after a failed return notification.

## Independent ownership witness

Peer coordination alone cannot distinguish a dead Mac from a partition between two live Macs. Ruru is therefore required for every **new** SwiftMesh deployment. Existing peer-only pairs remain supported as **legacy peer** deployments so they can be migrated deliberately; they do not have partition-safe ownership protection. Use one independent authority reachable by both Macs; do not run it solely on either bot Mac.

The preferred authority is **Ruru** (formerly SwiftMesh Witness), a separate native macOS Xcode app in its own repository (`johnwatso/ruru`, locally `~/Documents/GitHub/ruru`). It targets macOS 15 (Sequoia), with Intel and Apple silicon Release binaries. It provides a menu bar service, ownership history, Keychain credentials, and per-service connection details without running a bot or companion apps. Closing its window keeps the service running. It requires a logged-in user session and a Mac that stays awake. Its storage still lives under `~/Library/Application Support/SwiftMeshWitness/`.

Ruru guards up to 32 services from one listener, one database and one optional tunnel. Each service has its own cluster ID, bearer token and independent ownership term, so every service shares one endpoint. Ruru's Cloudflare API token and tunnel credentials never leave it.

Install Ruru on the independent Mac and use its Internet Access setup to enter a Cloudflare API token and a dedicated hostname. It creates and runs its own tunnel to the loopback listener; no separate reverse proxy is required. In Ruru, open **Guarding**, select the SwiftBot service and choose **Connection Details → Pair a Server → Create Code**. In SwiftBot, open SwiftMesh → Ruru → **Set Up Ruru…**, enter the code and Ruru's address, and choose **Request Pairing**. Approve the request in Ruru, review the address and cluster ID in SwiftBot, then click Connect ([how pairing works](RURU_PAIRING_CODE.md)). The code carries no secret; the bearer token is released only after approval. The endpoint, cluster ID and bearer token remain under Advanced for manual setup. The Python implementation under `Tools/SwiftMeshWitness/` remains a development protocol reference.

Once configured, Ruru appears on the SwiftMesh dashboard's Cluster Map above the Primary. Each Mac polls Ruru's unauthenticated `GET /health` every 15 seconds, which shows **Ready**, **Recovering** (a restart quarantine, 503) or **Unreachable**. The line to the Primary is solid, and the chip reads **Lease held**, only while this Mac holds an unexpired lease. Otherwise it is dashed. The probe is for display only and never grants or infers ownership.

Ruru outages also appear on the native Overview's SwiftMesh service and the
WebUI Overview, with guidance to check the Ruru Mac, network and Internet Access.
Activity records each observed outage/recovery transition once. A failed check
means **unreachable from this Mac**, not proof that Ruru's process stopped. The
display distinguishes an existing valid local lease from missing/expired
permission, and separates reachable restart quarantine from a network failure.
The backup-node status page receives optional `ruruHealth` and `ruruLeaseValid`
display fields through `/live`, without credentials or the Ruru endpoint. Older
payloads omit those fields and retain the existing layout. These flags do not
send Discord messages, grant permission, or change expiry, promotion or output
gating. They require SwiftBot to be running; detecting loss of both applications
or a shared network path requires monitoring from somewhere else.

SwiftBot also reports bounded local operational status when the configured Ruru
advertises that capability: configuration loading, credential approval, first
shared snapshot, direct peer sync, and Discord connection. It is visible in
the native SwiftMesh diagnostics and helps distinguish a healthy authority from
a degraded peer link. These reports are observation only—neither a degraded
report nor a missing report changes a lease, output gate, promotion, or
failover decision.

### Application-confirmed recovery in managed mode

An active SwiftBot can report one observation per Ruru connection and grant term.
The trigger is a Discord Gateway heartbeat acknowledgement received while running
after READY or RESUMED. No user message, synthetic Discord write or extra timer is
required. A quiet guild can therefore supply evidence. The first acknowledgement
may arrive well after a grant.

SwiftBot requires its own live session-bound lease, a verified sync term, the
coordinator's active ownership, a ready operational evaluation and the shared
Discord write permit. It excludes paused writes, import, transfer and demotion.
The asynchronous observer checks the service, owner, term and capability through
the active RuruClient, then checks that the connection, Gateway, grant and write
permit still match. Ruru validates the session again. The observer cannot acquire,
renew, release or switch ownership. Failed requests retry on a later eligible
heartbeat. Ruru deduplicates ambiguous delivery. Unsupported authorities are
skipped for that grant.

The measurement ends when Ruru records application confirmation. It includes
heartbeat scheduling and reporting latency. It does not measure Discord message
delivery, every automation, voice availability or the start of a real outage.

SwiftBot pins [RuruClient 0.4.0](https://github.com/johnwatso/ruru/tree/0.4.0/Clients/RuruClient)
at `4fba99833d804216a1fbaf280040d9faa3945fd2`. The observer calls the typed
client directly. Only authorities advertising `applicationConfirmation` v1
receive confirmations. Older authorities continue their usual lease operations.
Updating the package does not upgrade a running authority or bot.

To exercise the reporter and Gateway parser without launching SwiftBot, run
from SwiftBot with a fully materialised Ruru checkout and a local signing identity.

```sh
Tools/RecoveryRehearsal/rehearse.sh ../ruru "SwiftBot Local Development"
```

The runner checks the lockfile revision against the XcodeGen spec and project,
fetches that exact revision from GitHub and verifies the commit before building.
The authority comes from the supplied Ruru checkout and must support confirmation.
The runner copies inputs to a private temporary directory, builds RuruChaos,
signs disposable test products and runs two loopback participants. Each worker
uses an in-memory Gateway socket and a disabled Discord session-limit lookup.
The harness supplies test checkpoint, readiness and output state, checks that
blocked output cannot confirm, then requires acceptance followed by duplicate
suppression. Only synthetic effects and disposable identities are involved.
Keep raw rehearsal files private. Share only the aggregate summary.

### Preferred Primary (Ruru)

Ruru can store a **Preferred Primary** per service (Guarding → service → Preferred Primary). It is advisory intent, separate from the **Current Owner**, and never grants ownership. Each SwiftBot reads it with the service token via `POST /v1/service/policy` every 5 seconds while witness-backed SwiftMesh runs, following Ruru's [client contract](https://github.com/johnwatso/ruru/blob/main/Documentation/PRIMARY_PREFERENCE.md).

- **Identity:** the preference names a stable enrollment node ID, the same ID used for witness leases, never a display name or hostname. SwiftMesh’s **This Mac** section shows **Node Identity** for Ruru's Enter Node ID.
- **Who reclaims:** with a fresh preference naming a node, only that Standby's reclaim timer runs. It uses the existing coordinated handback: the owner freezes and drains, the target catches up, the owner commits and releases, then the target acquires a new lease before any output. The configured Primary no longer reclaims unless it is the preferred node, so the two rules can't take turns. With no preference (null), no witness, or an older Ruru that returns 404, the configured Primary reclaims as before.
- **Automatic handback setting:** the Auto-Reclaim switch and delay still apply to whichever Mac Ruru prefers, including a Fail Over. Off means no automatic return. Manual Promote stays an operator action and isn't limited by the preference.
- **Safety:** an automatic handback carries the target's node ID signed with its enrollment key. The owner refuses it unless the ID is verified and matches its own fresh preference. A preference change during catchup aborts before commit and the owner resumes. A commit, once recorded, is still replayed to the target. Nothing starts from a stale (over 15 s), unavailable, malformed or unknown-version read, nor while Ruru's `/health` isn't ready (restart quarantine). Cached intent is cleared on stop and whenever the witness endpoint, cluster ID or token changes.
- **Failover is unchanged:** if the preferred Mac is offline, unknown or not ready, the current owner keeps running, and a dead Primary is still replaced through a witness lease. Workers are never promoted by the preference. With Ruru unreachable, no lease means no output; there is no fallback election.

Mixed builds: an older Fail Over sends handbacks without a node ID; owners treat those as manual. An older owner ignores the new fields.

The default listener is `127.0.0.1:38990`. Configure the HTTPS endpoint, a stable cluster ID, and the bearer token on the Primary. A newly paired Failover receives the same valid configuration through the sealed credential response; existing paired nodes are not silently changed and can be migrated with a fresh pairing. Provisioning and deployment are separate from building SwiftBot.

SwiftBot includes its configured SwiftMesh node name as optional display metadata
on witness requests. The witness shows that name in Overview and Activity;
existing bot builds can be given a local nickname through Bot Details. Ownership
continues to use the stable node ID and term. Changing a name preserves the
client's current lease and deadline and never determines Primary preference.

The witness grants one owner per cluster, uses monotonically increasing terms, and refuses expired renewals. Live expiry uses a monotonic clock. New SwiftBot services use a five-minute lease; after a witness restart with outstanding leases, Ruru waits out the recorded grant before new acquisitions. A wall-clock change or reboot cannot prematurely release the previous owner's lease. The owner renews every five seconds. SwiftBot's Discord output gate and WebUI write gate check a local monotonic lease deadline even if the renewal task stalls. Loss of the witness stops bot output instead of permitting both Macs to operate. This trades availability for exclusive ownership when the authority is unavailable.

A renewal Ruru doesn't answer (a timeout, a network drop, or its restart quarantine) is retried every two seconds while the local deadline holds. The owner demotes, closing its Discord gateway, only when Ruru refuses the renewal or that deadline passes. A configured Primary, or Ruru's Preferred Primary, with no other Primary to watch keeps trying to acquire a lease every five seconds. That is how it recovers after losing its lease, after starting while Ruru was unreachable, or after Ruru restarts. Ruru arbitrates these attempts, so they never take ownership from another Mac. A Ruru restart, including installing a Ruru update, therefore pauses the bot for about 30–40 seconds rather than forcing a failover.

Both Macs must use the same Ruru service. Each node reports its Ruru fingerprint (cluster ID and endpoint host, never the token) in its mesh health, and a Standby remembers the owner's. A Standby with no Ruru, or a different one, refuses to take over or hand back, and SwiftMesh shows why. Managed backups use their own Ruru pairing and transfer identity. Builds from before this check report no fingerprint and are not held to it.

SwiftBot clears local permission before sending a lease release to Ruru. A late renewal can only update the grant it started with. If the Mac changes witnesses while waiting for a grant, SwiftBot discards the old reply and uses the original connection to return the grant when possible.

The protocol fences ownership decisions; already-sent Discord HTTP requests can still complete. Discord does not enforce SwiftMesh fencing tokens. This is not a guarantee of exactly-once external effects.

## What is shared

The snapshot is an explicit allowlist, with a complete manifest, deletions, a persisted `(leader term, revision)`, bounded sizes, and a disk transaction journal. Unknown files, malformed automation/checkpoint data, stale revisions, and conflicting content at the same revision are rejected before installation. Local machine configuration is merged rather than overwritten.

Shared state includes bot behavior, Automations, essential game-provider configuration, voice/community history, command cooldowns, and saved automation executions. Wiki context and conversation records use the existing mesh replication routes. Conversation cursors follow chronological record order; UUIDs are opaque identities, not timestamps. Cursor timestamps supplement the older ID-only cursor format.

The encrypted credential response requires both mesh authentication and an Ed25519 signature from an approved node. Each node keeps its private signing key in Keychain; new managed enrollment sends only public keys in its request. The authoritative approval list replicates public verification keys, so one node cannot impersonate another after its own approval is revoked. The response includes the Discord bot token, Discord OAuth secret, and essential game-provider tokens. Cloudflare and SwiftMiner credentials are excluded. Revoking a pairing blocks future secret fetches; it cannot erase secrets already copied to another Mac. Remove an untrusted node by rotating the shared transport key and any credentials it previously received.

## Automation and computation recovery

Automation executions save their next step, due time, AI output, and event context before and after effects. Delays resume from their due time after promotion and Discord READY. Completed message-triggered runs are deduplicated by rule and message ID. Disabled or deleted rules do not resume.

An action that was admitted but not acknowledged before a crash is reported as **Needs review** in the automation log and is held rather than automatically repeated. A crash can occur after Discord accepted an action but before the checkpoint was saved. Review the destination before manually repeating it. Checkpoints contain no bot token and retain completed entries for seven days, with a 1,000-entry bound.

New nodes poll for typed AI-reply, Wiki-lookup, and playlist-import jobs over an outbound connection. Jobs carry a stable UUID, input hash, leader term, deadline, and attempt. Worker results are persisted and deduplicated across retries/restarts; conflicting inputs, expired jobs, obsolete leadership, and exhausted capacity are rejected. Worker capacity is two computations; dispatch waits at most 25 seconds before local fallback. Workers never send the computed result to Discord themselves. Legacy peers retain their older direct-request fallback until upgraded.

Routine follower sync runs every 15 seconds. A sudden Primary crash can lose events/checkpoints since the last successful sync. The standby connects to Discord only after promotion, so Gateway events in that connection gap are not guaranteed to be recovered. This implementation does not provide lossless event ingestion, shared browser sessions, companion-app relocation, or cross-host recording availability.

## Validation and rollout

Use matching builds on both Macs. Tests cover ownership refusal/expiry, monotonic terms, coordinated and aborted handback, authenticated WebUI mesh routing, outbound-only offloading, revisioned snapshot import, durable job deduplication, and delayed/ambiguous automation recovery. The witness has independent concurrency, expiry, restart, and fencing tests.

Before production rollout, configure both addresses and OAuth callbacks, deploy the independent witness if partition safety is required, then run a controlled two-Mac failure and return drill. Repository tests do not exercise live Discord, a live Cloudflare tunnel, or a deployed witness.
