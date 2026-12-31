import Darwin
import Foundation

private let usage = """
swiftbotctl [status | COMMAND]
Start without arguments for an interactive session. Match the pairing number
in SwiftBot → Settings → Advanced on the active SwiftMesh Primary.
For SSH use ssh -t HOST /Applications/SwiftBot.app/Contents/MacOS/swiftbotctl

  status                         Check the window without pairing
  roles | channels | members     Read live Discord metadata
  alerts | snapshot              Voice alerts or the complete access snapshot
  role rename ROLE NEW NAME      Preview a role rename (spaces are fine)
  role create NAME               Preview a new role with no permissions
  role trim ROLE MASK            Clear the specified decimal permission bits
  member add|remove USER ROLE    Change an ordinary member role
  visibility CHANNEL ROLE show|hide|inherit
                                 Set only the View Channel override
  connect CHANNEL ROLE allow|deny|inherit
                                 Set only Connect for a voice or stage channel
  category archive CATEGORY ROLE
                                 Replace category and text channel overrides.
                                 ROLE reads history. Administrators keep full access.
  alert exclude RULE CHANNEL     Remove a source from a simple voice alert
  alert disable RULE             Disable a simple voice alert
  apply PLAN                     Apply a preview once within 2 minutes
  help | quit                    Show commands or close the session

Use IDs from the snapshot. To edit, choose Allow Changes in SwiftBot before
starting the session. Preview and apply edits here without returning to Settings.
A new preview replaces the last one. Disconnecting ends the grant.
"""

private func notice(_ text: String) {
    FileHandle.standardError.write(Data(text.utf8))
}

private func output(_ response: ControlResponse) throws {
    guard response.ok else { throw ControlError(response.text) }
    print(response.text)
    fflush(nil)
}

private func run(_ arguments: [String]) throws {
    if ["--help", "-h", "help"].contains(arguments.first ?? "") {
        print(usage)
        return
    }
    let path = ControlSocket.folder.appendingPathComponent("control.sock").path
    let status = arguments == ["status"]
    if !arguments.isEmpty && !status && ![["snapshot"], ["roles"], ["members"], ["channels"], ["alerts"]].contains(arguments) {
        throw ControlError("Run swiftbotctl without arguments to preview and apply changes.")
    }
    if status && !FileManager.default.fileExists(atPath: path) {
        print("Off")
        return
    }
    let socket = try ControlSocket()
    try socket.address(path, operation: Darwin.connect)
    try socket.verifyUser()
    try socket.send([status ? "status" : "pair"])
    let reply = try socket.receive(ControlResponse.self)
    if status { return try output(reply) }
    guard reply.ok else { throw ControlError(reply.text) }
    notice("Compare \(reply.text) in SwiftBot → Settings → Advanced. Approve within 60 seconds.\n")
    let accepted = try socket.receive(ControlResponse.self)
    guard accepted.ok else { throw ControlError(accepted.text) }
    notice("Paired. \(accepted.text)\n")
    if !arguments.isEmpty {
        try socket.send(arguments)
        return try output(socket.receive(ControlResponse.self))
    }

    let interactive = isatty(STDIN_FILENO) == 1
    if interactive { notice("Type help for commands or quit to revoke access.\n") }
    while true {
        if interactive {
            notice("swiftbotctl> ")
            // Wake an idle SSH terminal on expiry, revocation or loss of ownership.
            var inputs = [pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0),
                          pollfd(fd: socket.descriptor, events: Int16(POLLIN), revents: 0)]
            while poll(&inputs, 2, -1) < 0 {
                if errno != EINTR { throw ControlError.closed }
            }
            guard inputs[1].revents == 0 else { throw ControlError.closed }
        }
        guard let line = readLine() else { return }
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.isEmpty { continue }
        if words == ["quit"] || words == ["exit"] { return }
        if words == ["help"] { print(usage); continue }
        try socket.send(words)
        let result = try socket.receive(ControlResponse.self)
        if !result.ok && interactive {
            notice("\(result.text)\n")
        } else {
            try output(result)
        }
    }
}

do {
    try run(Array(CommandLine.arguments.dropFirst()))
} catch {
    notice("swiftbotctl: \(error.localizedDescription)\n")
    exit(EXIT_FAILURE)
}
