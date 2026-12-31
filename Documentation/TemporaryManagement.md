# Temporary management with swiftbotctl

A Mac operator can pair **one terminal with one Discord server for up to 30 minutes**. Only the active SwiftMesh Primary can grant access, and it must be connected to Discord. Standalone, Standby and Worker nodes show a disabled switch. The timer starts when you switch access on, including time spent pairing.

Only the native macOS app can start a session, choose whether to allow changes and pair a terminal. The Web UI and CLI cannot grant, upgrade or extend access. A change of Primary ends the session. Once the new Primary is active, start a new session and pair again on that Mac. Restarting SwiftBot also clears access.

## Start and end a session

1. On the active Primary, open **SwiftBot → Settings (⌘,) → Advanced → Temporary Management Access**. Select a server. Access is read-only by default. For editing, turn on **Allow changes for this session** before starting. The choice lasts for this session only.
2. Switch on **Allow swiftbotctl for 30 minutes**.
3. Run the bundled client in Terminal on the Mac, or use an existing SSH login for the same macOS account. Substitute the host name in this example.

   ```sh
   ssh -t HOST /Applications/SwiftBot.app/Contents/MacOS/swiftbotctl
   ```

4. Compare the six digits in that terminal with the number in Settings. If they match, choose **Pair Read-Only** or **Pair and Allow Changes**, depending on the selected access, within 60 seconds. Decline unexpected requests. You can close Settings once paired.
5. Type `help` for commands. Use `quit` or turn the switch off to end access early. A closed terminal, lost Discord connection, loss of output authority or app restart ends the grant. A command cannot open or extend the window.

Use the actual path shown in Settings if you installed the app elsewhere. Running the tool with `status` checks availability without pairing. A single read command such as `roles` also works as an argument. It pairs once and exits, ending the window.

## Inspect and edit

Inside an interactive session, `roles`, `channels`, `members`, `alerts` and `snapshot` return JSON. A snapshot includes role permissions and positions, visible channels and their overrides, members and assigned roles, and supported voice alerts. Members require the Discord Server Members intent. Member reads stop at 20,000 entries and report an error instead of returning a partial list. Protect the terminal scrollback and any saved output. Restoring permissions from a snapshot requires manual review.

In a session that allows changes, preview and apply as many supported edits as you need in Terminal without another prompt on the Mac. Each edit command shows a preview. Review it and run `apply PLAN` with the displayed ID within two minutes. Each ID works only once. A new preview cancels its predecessor. SwiftBot reads Discord again and refuses a stale preview. A server can still change while a request is in flight. If a result is uncertain, inspect the live state before planning another change.

| Preview command | Effect |
| --- | --- |
| `role rename ROLE New name` | Rename an ordinary role in place. |
| `role create New name` | Create a role with zero base permissions. |
| `role trim ROLE 131072` | Remove the mass mention bit. The last argument is a decimal mask of bits to clear. |
| `member add USER ROLE` or `member remove USER ROLE` | Change a human member’s ordinary role. Review private channel access first. |
| `visibility CHANNEL ROLE show`, `hide` or `inherit` | Set, deny or clear the role’s View Channel override. Other bits remain unchanged. For @everyone only hide is allowed. |
| `alert exclude RULE CHANNEL` | Remove a source from a simple voice notification. The last source cannot be removed. |
| `alert disable RULE` | Disable a simple voice notification. |

Use IDs from the snapshot. Names can contain spaces and need no quote marks inside the interactive session. Discord enforces role hierarchy. Check overlapping roles, member-specific overrides and category sync in Discord. Changing visibility can expose history or hide channels. Managed roles, administrator roles, arbitrary API calls, deletion of roles and channels, and moderation actions are outside the command set. Only single-destination, send-only voice alerts with explicit local channels are editable.

## Security boundary

The app creates a user-only Unix socket at `~/.swiftbot/control.sock`, checks the peer account and the bundled helper’s code signature, and binds approval to the connection. The bot token stays in SwiftBot. The SSH service and login permissions are unchanged. SSH already gives access to the macOS account, so do not share that login with an untrusted operator. Protect both the SSH client and the Mac’s graphical session.

SwiftBot records management actions in its existing audit history. Discord writes use the active owner’s output permit and a separate monotonic session deadline. Revocation stops new actions and cancels outstanding work. Discord may already have processed a request sent before cancellation. Review the server before retrying.
