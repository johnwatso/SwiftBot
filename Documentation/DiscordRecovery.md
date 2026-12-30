# Discord recovery and output after interruptions

## Diagnose the current incident

Check the live gateway state and last ACK age first. Activity separates the
current connection from the retained log counts. A session can predate a
reconnect. SwiftMesh shows the current role, lease, checkpoint, last report
attempt and last acceptance for this connection. Recent events include a
short launch identifier, local connection identifier and term in UTC. They
are bounded to 32 entries in memory and show the latest 12 in the WebUI.
They reset with the authority connection. A missing entry leaves impact
unknown. Compare the service, Mac, term and timestamp with Ruru Activity.

A managed node never derives backup coverage from its own local topology.
Expired, unsupported or unavailable Ruru evidence is unverified. Confirm
Ruru's priority order and actual backup state before taking action. A held
lease grants permission. Check for a subsequent Discord ACK and a completed
application task separately. An application acknowledgement represents a
point in time. It cannot establish continued service after that instant.

SwiftBot allows 15 seconds for HELLO and 30 seconds for READY or RESUMED.
The heartbeat watchdog remains independent of a blocked send. Reconnect
cancels the old transport without waiting for the peer to close. Terminal
rejections cancel a scheduled retry. Check credentials or intents before
starting again. Transient activation preflight retries stop after five
attempts and remain subject to ownership and run intent.

The first heartbeat is scheduled from HELLO with a random offset inside
Discord's interval. Later heartbeats use a continuous clock. After a transport
failure during RESUME, retries alternate between Discord's supplied resume
host and the original Gateway. They retain the sequence and session until
Discord invalidates them. A non-resumable invalidation during backoff also
clears the cursor. An old socket cannot send new work during that delay.

The console shows the current retry reason and clears the previous socket's
ACK on reconnect. The system log category `discord.gateway` records socket starts,
retry causes and successful handshakes using the connection number. No token,
session ID, raw URL or remote error text is needed for this trace. A socket
start is an attempt. Look for READY or RESUMED, a fresh ACK and an application
result before concluding recovery.

## Unconfirmed output

An external receiver can apply a request after our local permission expires.
Revoking local work cannot undo a request that already left this Mac.

| Path | Decision and reconciliation |
| --- | --- |
| Gateway session | IDENTIFY and RESUME check the current permit at the socket boundary. A new session consumes the Discord start budget. Reconnect may resume the prior cursor only when still valid. |
| JSON and attachment messages | One message nonce is retained across rate-limit retries. A caller's stable nonce is preserved. Discord checks recent nonces only. After uncertain completion inspect the target channel and any durable delivery record before deciding to resend. |
| Edits, moderation, interactions and other REST mutations | Check current remote state and audit history by operation time. A timeout, transport failure, lost generation, or ambiguous server result after dispatch increments the launch counter. A definitive rejection before sending does not. The transport automatically retries only an explicit rate-limit response while still authorized. Do not repeat irreversible work on an ambiguous result. |
| Presence and voice | Recheck the captured output generation. Discard retired streams and queued work. Reconcile the live session and desired presence, and never replay expired audio. |
| Checkpoints | Candidate eligibility is withheld during installation. Confirm a matching receipt and verified revision before treating a standby as ready. Failed or oversized exports keep the prior checkpoint and surface a per-peer problem. |

The REST counter is conservative and local to this launch. Activity shows the
count and the system log records the time, attempt ID and generation. These
records omit URLs, message text and credentials. A crash before observation
may leave no result. Check the destination even if no counter was recorded.
See [Discord Create Message](https://docs.discord.com/developers/resources/message#create-message)
and the [Gateway reference](https://docs.discord.com/developers/events/gateway).

### Gateway status in Ruru

The v1 operational report distinguishes `connecting`, `reconnecting`, `connected`
and `not_connected` on the Discord component using the bot's own current
phase. A passive server reports `standby`. Missing credentials still take
priority. Neither connection attempt counts as ready. Reports use the
existing cadence and client version. An expired sample only describes
the last observation. A current heartbeat or fresh owner grant cannot
establish that Discord accepted a command.
