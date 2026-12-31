import Darwin
import Foundation
import Security

/// The endpoint exists only while Settings has a live grant. A directory lock
/// prevents two running copies of SwiftBot from unlinking each other's endpoint.
final class ManagementListener {
    private let source: DispatchSourceRead
    private let path: String
    private let lock: Int32

    init(folder: URL = ControlSocket.folder, acceptClient: @escaping @MainActor @Sendable (ControlSocket) -> Void) throws {
        let root = folder.path
        let path = folder.appendingPathComponent("control.sock").path
        let unavailable = ControlError("Cannot secure the management socket in ~/.swiftbotctl.")
        guard mkdir(root, 0o700) == 0 || errno == EEXIST else { throw unavailable }
        let lock = open(root, O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard lock >= 0 else { throw unavailable }
        var info = stat()
        var bound = false
        do {
            guard fstat(lock, &info) == 0 else { throw unavailable }
            guard info.st_uid == geteuid(), info.st_mode & 0o777 == 0o700 else {
                throw ControlError("The ~/.swiftbotctl folder must belong to your Mac account and have owner-only permissions (0700).")
            }
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
                if errno == EWOULDBLOCK { throw ControlError("Close the management session in the other copy of SwiftBot first.") }
                throw unavailable
            }
            if lstat(path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid(), unlink(path) == 0 else { throw unavailable }
            }
            let server = try ControlSocket()
            try server.address(path, operation: Darwin.bind)
            bound = true
            guard chmod(path, 0o600) == 0, fcntl(server.descriptor, F_SETFL, O_NONBLOCK) == 0,
                  listen(server.descriptor, 4) == 0 else { throw unavailable }
            let queue = DispatchQueue(label: "dev.swiftbot.local-control")
            let source = DispatchSource.makeReadSource(fileDescriptor: server.descriptor, queue: queue)
            source.setEventHandler {
                let fd = Darwin.accept(server.descriptor, nil, nil)
                guard fd >= 0, let client = try? ControlSocket(fd), fcntl(fd, F_SETFL, 0) == 0 else { return }
                do {
                    try client.verifyUser()
                    try Self.verifyClient(fd)
                    Task { @MainActor in acceptClient(client) }
                } catch {
                    client.stop()
                }
            }
            source.setCancelHandler { server.stop() }
            self.lock = lock
            self.source = source
            self.path = path
            source.resume()
        } catch {
            if bound { unlink(path) }
            close(lock)
            throw error
        }
    }

    deinit {
        source.cancel()
        unlink(path)
        close(lock)
    }

    // Bind the peer to the actual helper shipped in this app, including local
    // Debug signatures. Never look up a process by a reusable PID alone.
    private static func verifyClient(_ fd: Int32) throws {
        var audit = audit_token_t()
        var size = socklen_t(MemoryLayout.size(ofValue: audit))
        let rejected = ControlError("Use this copy of SwiftBot’s bundled swiftbotctl.")
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &audit, &size) == 0, size == MemoryLayout.size(ofValue: audit),
              let helper = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("swiftbotctl")
        else { throw rejected }
        let attributes = [kSecGuestAttributeAudit: withUnsafeBytes(of: audit) { Data($0) }] as CFDictionary
        var code: SecCode?
        var expected: SecStaticCode?
        var actual: SecStaticCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(code, [], &actual) == errSecSuccess, let actual,
              SecStaticCodeCreateWithPath(helper as CFURL, [], &expected) == errSecSuccess, let expected,
              let hash = signingHash(expected), signingHash(actual) == hash else { throw rejected }
    }

    private static func signingHash(_ code: SecStaticCode) -> Data? {
        var dictionary: CFDictionary?
        guard SecCodeCopySigningInformation(code, [], &dictionary) == errSecSuccess else { return nil }
        return (dictionary as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
    }
}

extension ControlSocket {
    var isDisconnected: Bool {
        var byte: UInt8 = 0
        let count = recv(descriptor, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
        return count == 0 || (count < 0 && errno != EAGAIN && errno != EINTR)
    }

    /// Never park the main actor or a Swift cooperative executor on terminal input.
    func blockingIO<T: Sendable>(_ work: @escaping @Sendable (ControlSocket) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { try work(self) })
            }
        }
    }

    func readCommand() async throws -> [String] {
        try await blockingIO { try $0.receive([String].self, limit: 4096) }
    }

    func respond(_ response: ControlResponse) async throws {
        try await blockingIO { try $0.send(response) }
    }
}
