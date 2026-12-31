import Foundation

/// Local, non-persistent authority. Only Settings can open a window or approve
/// a connection. No session, preview or approval is shared with a standby.
@MainActor
final class ManagementAccess: ObservableObject {
    @Published private(set) var grant: ManagementGrant?
    @Published private(set) var pairingNumber: String?
    private(set) var pairingDeadline: ContinuousClock.Instant?
    @Published private(set) var paired = false
    @Published private(set) var error: String?

    private weak var model: AppModel?
    private var listener: ManagementListener?
    private var connection: ControlSocket?
    private var clients: [UUID: ControlSocket] = [:]
    private var observer: Task<Void, Never>?
    private var session: Task<Void, Never>?
    private var plan: Plan?

    private struct Plan {
        let id = UUID()
        let deadline = ContinuousClock.now + .seconds(120)
        let words: [String]
        let change: ManagementInventory.Change
        let baseline: ManagementInventory
    }

    static func unavailableReason(on app: AppModel, guild: String) -> String? {
        guard app.isManagementPrimary else { return "Only the active SwiftMesh Primary can start a session." }
        guard app.status == .running, !app.connectedServers.isEmpty else { return "Connect SwiftBot to Discord to start a session." }
        guard app.connectedServers[guild] != nil, let id = UInt64(guild), id > 0, String(id) == guild else {
            return "Choose the server this session can manage."
        }
        return nil
    }

    func open(on app: AppModel, guild: String, writable: Bool, folder: URL = ControlSocket.folder) {
        guard grant == nil else { return }
        error = Self.unavailableReason(on: app, guild: guild)
        guard error == nil else { return }
        guard let generation = app.service.managementOutputGeneration else {
            error = "Wait for the Primary to finish connecting to Discord."
            return
        }
        let window = ManagementGrant(guild: guild, ownerGeneration: generation, writable: writable)
        do {
            listener = try ManagementListener(folder: folder) { [weak self] socket in
                self?.accept(socket, window: window)
            }
        } catch {
            self.error = error.localizedDescription
            return
        }
        model = app
        grant = window
        audit("Window opened", window.accessDescription)
        observer = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.grant === window else { return }
                guard self.current(window), self.connection?.isDisconnected != true else {
                    self.close()
                    return
                }
                if let plan = self.plan, plan.deadline <= .now { self.plan = nil }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func close() {
        guard let grant else { return }
        grant.revoke()
        observer?.cancel()
        observer = nil
        session?.cancel()
        session = nil
        clients.values.forEach { $0.stop() }
        clients.removeAll()
        listener = nil
        connection = nil
        pairingDeadline = nil
        pairingNumber = nil
        plan = nil
        paired = false
        audit("Window closed")
        self.grant = nil
        model = nil
    }

    var previewID: UUID? { plan?.id }

    func approveConnection(_ number: String) {
        guard let grant, current(grant), pairingNumber == number,
              let cutoff = pairingDeadline, .now < cutoff else { return }
        pairingDeadline = nil
        pairingNumber = nil
        paired = true
        audit("CLI paired", grant.accessDescription)
    }

    private func current(_ window: ManagementGrant) -> Bool {
        guard let model, grant === window, model.status == .running, model.isManagementPrimary,
              model.connectedServers[window.guild] != nil else { return false }
        return window.permits(model.service.managementOutputGeneration)
    }

    private func audit(_ action: String, _ detail: String = "", level: AuditLogEntry.Level = .info) {
        guard let grant else { return }
        model?.recordAudit(source: .bot, actor: "swiftbotctl", action: action, detail: "\(grant.guild) · \(detail)", level: level)
    }

    private func accept(_ socket: ControlSocket, window: ManagementGrant) {
        guard current(window), clients.count < 4 else { return }
        let id = UUID()
        clients[id] = socket
        Task {
            defer { clients[id] = nil }
            let timeout = Task {
                try await Task.sleep(for: .seconds(5))
                socket.stop()
            }
            defer { timeout.cancel() }
            guard let hello = try? await socket.readCommand(), current(window) else { return }
            timeout.cancel()
            if hello == ["status"] {
                try? await socket.respond(ControlResponse(statusText(window)))
                return
            }
            guard hello == ["pair"], connection == nil else {
                try? await socket.respond(ControlResponse("Another session is pending or paired.", ok: false))
                return
            }
            connection = socket
            let task = Task { await self.serve(socket, window: window) }
            session = task
            await task.value
            if grant === window { close() }
        }
    }

    private func statusText(_ window: ManagementGrant) -> String {
        let seconds = max(0, ContinuousClock.now.duration(to: window.deadline).components.seconds)
        return "\(paired ? "Connected" : "Waiting") · \(seconds)s remaining · \(window.accessDescription)"
    }

    private func serve(_ socket: ControlSocket, window: ManagementGrant) async {
        do {
            guard current(window) else { return }
            let number = String(Int.random(in: 100_000...999_999))
            let cutoff = min(window.deadline, ContinuousClock.now + .seconds(60))
            pairingDeadline = cutoff
            pairingNumber = number
            try await socket.respond(ControlResponse(number))
            while !paired {
                guard current(window) else { return }
                guard ContinuousClock.now < cutoff else {
                    error = "Pairing timed out. Start a new session to try again."
                    return
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard current(window) else { return }
            try await socket.respond(ControlResponse(statusText(window)))
            while current(window) {
                let words = try await socket.readCommand()
                guard current(window), !socket.isDisconnected else { return }
                let response: ControlResponse
                do {
                    response = try await command(words, window: window)
                } catch {
                    let message = (error as? ControlError)?.message ?? "Request failed. Verify the live state before retrying."
                    audit("Command rejected or unconfirmed", message, level: .warning)
                    response = ControlResponse(message, ok: false)
                }
                guard current(window) else { return }
                try await socket.respond(response)
            }
        } catch {
            // Returning releases this one connection and ends the window.
        }
    }

    private func command(_ input: [String], window: ManagementGrant) async throws -> ControlResponse {
        guard let model, let command = input.first, paired, current(window) else { throw ControlError.closed }
        if input == ["status"] { return ControlResponse(statusText(window)) }
        let reading = input.count == 1 && ["roles", "channels", "members", "alerts", "snapshot"].contains(command)
        guard reading || window.writable else { throw ControlError("This session is read-only.") }
        var words = input
        var previous: Plan?
        if command == "apply" {
            guard input.count == 2, let plan, plan.id.uuidString == input[1], plan.deadline > .now else {
                throw ControlError("No matching preview. Preview again.")
            }
            previous = plan
            words = plan.words
        }
        guard let operation = words.first else { throw ControlError("Empty command.") }
        if !reading {
            guard ["role", "member", "visibility", "connect", "category", "alert"].contains(operation) else {
                throw ControlError("Unknown command. Type help.")
            }
            plan = nil // Consume or replace before the first suspension, even on failure.
        }
        let client = try await model.service.managementClient(window)
        var snapshot = try await client.snapshot(includeMembers: ["members", "member", "snapshot"].contains(operation))
        guard current(window), !Task.isCancelled else { throw ControlError.closed }
        snapshot.alerts = model.automationStore.rules.compactMap { snapshot.alert($0) }
        if reading {
            audit("Read \(operation)")
            return try ControlResponse(snapshot.read(operation))
        }
        snapshot.sortForReview()
        let change = try snapshot.plan(words, rules: model.automationStore.rules)
        try await client.checkRoleAuthority(for: change, in: snapshot)
        guard current(window), !Task.isCancelled else { throw ControlError.closed }
        if let previous {
            guard current(window), connection?.isDisconnected == false else { throw ControlError.closed }
            guard previous.deadline > .now else { throw ControlError("Preview expired. Preview again.") }
            guard previous.change == change, previous.baseline == snapshot else {
                throw ControlError("Server data changed since the preview. Check the current state and preview again.")
            }
            audit("Applying change", change.detail)
            if case .alert(let old, let new) = change {
                guard model.automationStore.replaceVoiceAlert(old: old, new: new) else {
                    throw ControlError("Could not save the alert.")
                }
            } else {
                try await client.apply(change)
            }
            guard current(window) else { throw ControlError.closed }
            audit("Change applied", change.detail, level: .ok)
            if case .archive(let archive) = change {
                return ControlResponse("Applied. Verified the category and \(archive.children.count) synced channels.")
            }
            return ControlResponse("Applied.")
        }
        let preview = Plan(words: words, change: change, baseline: snapshot)
        plan = preview
        audit("Preview", change.detail)
        let lines: [String]
        if case .archive(let archive) = change {
            lines = archive.previewLines
        } else {
            lines = [change.detail]
        }
        let detail = try lines.map { try ManagementInventory.display($0) }.joined(separator: "\n")
        return ControlResponse("Preview \(detail)\nTo apply this change within two minutes, run\napply \(preview.id.uuidString)")
    }
}
