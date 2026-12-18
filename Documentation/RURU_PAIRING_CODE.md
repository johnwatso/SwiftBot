# Pairing SwiftBot with Ruru

SwiftBot pairs with a Ruru service using Ruru's single-use **pairing codes**,
such as `7KQ4-M2XP`. A code carries no credentials, so it is safe to read out
or type. Ruru releases the service's connection details only after its operator
approves the request in Ruru. (Earlier pre-release builds used `RURU1:` codes
that embedded the bearer token; that format has been removed.)

## In Ruru

Open the SwiftBot service's **Connection Details → Pair a Server → Create
Code**. Once Ruru has a public address it also shows one copyable line with
the address and the code, such as `ruru.example.com 7KQ4-M2XP`
(RuruClient's `RuruPairingInvite`); it carries no credentials. The code expires after 10 minutes and can be used once. Ruru notifies
the operator when a server requests pairing, and shows **Approve** and
**Reject** on the service page and in Connection Details.

## Adding a backup through the Primary

The Primary must be running a managed SwiftBot service with an active, session-bound lease. Both Macs need HTTPS access to the same Ruru address. Only the operator needs access to the Ruru console.

1. On the new Mac choose **Join as Backup** during setup or in SwiftMesh settings. Keep that window open. Copy its request to the operator and verify the ten-character request check against the one shown on that Mac.
2. In the active Primary’s WebUI, sign in as an administrator within the last 15 minutes and open **SwiftMesh → Add Backup**. Paste the request, type the check from the backup and enter a fresh eight-character pairing code from the existing service in Ruru.
3. Choose **Request Pairing**. Match the expected Mac and the verification number shown by the Primary with the pending request in Ruru before approving. Reject unexpected requests. Never replace an existing node to approve an unfamiliar Mac.
4. On the new Mac paste the encrypted reply, enter the reply check from the trusted Primary WebUI and confirm replacement of this Mac’s shared settings and bot credentials. Verify the check through a trusted channel independent of any untrusted clipboard or message relay. Keep both devices under operator control.
5. After joining, clear the request in the Primary WebUI. Check **Overview** on the backup for verified sync and review readiness in Ruru. The backup leaves onboarding as soon as the managed configuration is saved. The active Mac sends the Discord credentials through the existing encrypted checkpoint flow. A pending sync is insufficient for takeover.

The backup generates a disposable X25519 reply key. Only the public half, public transfer key, node ID and display name travel in the request. The Primary uses its configured endpoint and the existing RuruClient pairing protocol. It handles the new node credential transiently, checks the service and seals the reply with X25519, HKDF-SHA256 and ChaChaPoly bound to the request. The browser receives ciphertext. Neither the Primary’s token nor the Discord token is part of the reply. The backup checks its own enrollment, the operator-supplied reply check and the authority’s live transfer directory before saving a standby connection in Keychain.

The admin-only POST route `/api/swiftmesh/backup` requires a recent administrator sign-in, a writable session and CSRF checks over HTTPS or local loopback. It supports `start`, `status` and `close`. Only one request is held in memory, bound to the initiating session, connection and current lease. Reopen the dialog in that session within ten minutes to resume. The local request expires after 15 minutes or when the backup closes its window. Clearing or stopping the request cannot revoke an approval already issued by Ruru. If a reply was lost, review pending requests and revoke any unused pairing in Ruru before retrying.

## Ruru outages

The active Primary retries renewal while its existing lease remains valid. When permission expires it must stop output. A standby requires an explicit grant before activating. The old Stay as Primary preference is retired. Automatic return, priority and automatic failover in Ruru govern selection while the authority is available. They cannot extend a local deadline. If only one Mac loses connectivity, the authority may still be able to select a different Mac.

## Direct setup and recovery

SwiftMesh → Ruru → **Set Up Ruru…**:

1. Paste the line from Ruru, which fills both fields, or enter the code (any
   case, spaces or a dash; alphabet `23456789ABCDEFGHJKMNPQRSTVWXYZ`) and
   Ruru's HTTPS address separately.
2. **Request Pairing** runs `RuruPairing.pair`
   (`Services/MeshWitnessClient.swift`):
   - `POST /v1/pair` with `{"code","nodeID","nodeName"}` and no bearer token.
     The node ID is this Mac's SwiftMesh enrollment ID. Ruru uses the code up
     and returns 202 with a `pairingID`.
   - SwiftBot polls `POST /v1/pair/status` while showing "Waiting for approval
     in Ruru…" (cancellable).
3. On approval (200 with `clusterID` and `token`) SwiftBot saves them to
   Keychain through `MeshWitnessSettingsStore` and closes the sheet. Approving
   the named server in Ruru is the confirmation; there is no second Connect step.

404 `invalid_code` means wrong, used or expired; any other 404 means the Ruru
predates pairing codes. 403 is a rejection, 410 an expiry, 429 too many wrong
codes. Requests time out after 10 minutes. Errors never include the token.

The WebUI offers the same pairing on **SwiftMesh → Ruru → Connect Ruru…**
(admin, CSRF-checked `ruruPair` / `ruruPairCancel` actions). The browser sends
only the pasted line; the token Ruru releases goes straight to this Mac's
Keychain and never reaches the browser. The WebUI only makes a first
connection: changing or disconnecting Ruru stays in the native app.

**Advanced** keeps manual entry of the endpoint, cluster ID and bearer token. Each Mac has a distinct node-bound credential. A legacy peer credential sync must never install another Mac’s Ruru token. Use the Primary workflow above for new managed backups. Direct pairing remains available in settings for initial service setup and recovery.
