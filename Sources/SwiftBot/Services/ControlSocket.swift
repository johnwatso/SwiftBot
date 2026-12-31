import Darwin
import Foundation

/// One length-prefixed JSON frame per request/response. Shared only by the app and
/// its bundled client. Neither side opens a TCP port or reads SSH configuration.
struct ControlError: LocalizedError, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
    static let closed = Self("Management access is off or the session ended.")
}

struct ControlResponse: Codable, Sendable {
    let ok: Bool
    let text: String
    init(_ text: String, ok: Bool = true) {
        self.ok = ok
        self.text = text
    }
}

/// Immutable descriptor. shutdown interrupts a pending read. Only deinit closes
/// it, so a racing cancellation cannot close a subsequently reused descriptor.
final class ControlSocket: Sendable {
    // Patchy can create ~/.swiftbot with ordinary directory permissions.
    // The listener needs an independently owned, private directory.
    static let folder = managementFolder(in: FileManager.default.homeDirectoryForCurrentUser)

    static func managementFolder(in home: URL) -> URL {
        home.appendingPathComponent(".swiftbotctl", isDirectory: true)
    }

    let descriptor: Int32

    init(_ accepted: Int32? = nil) throws {
        let fd = accepted ?? socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlError("Cannot open local socket.") }
        descriptor = fd
        var yes: Int32 = 1
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes))) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0
        else { throw ControlError.closed }
    }

    deinit { close(descriptor) }

    func stop() { shutdown(descriptor, SHUT_RDWR) }

    func verifyUser() throws {
        var user = uid_t.max
        var group = gid_t.max
        guard getpeereid(descriptor, &user, &group) == 0, user == geteuid() else {
            throw ControlError("Only the account running SwiftBot may connect.")
        }
    }

    func address(_ path: String, operation: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) throws {
        var address = sockaddr_un()
        let bytes = Array(path.utf8) + [UInt8(0)]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            throw ControlError("The management socket path is too long.")
        }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let length = socklen_t(address.sun_len)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { operation(descriptor, $0, length) }
        }
        guard result == 0 else { throw ControlError.closed }
    }

    func send<T: Encodable>(_ value: T) throws {
        let data = try JSONEncoder().encode(value)
        guard data.count <= 8_388_608 else { throw ControlError("Response too large.") }
        var frame = withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) }
        frame.append(data)
        try frame.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.send(descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset, 0)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw ControlError.closed }
                offset += count
            }
        }
    }

    func receive<T: Decodable>(_ type: T.Type, limit: Int = 8_388_608) throws -> T {
        let length = try read(4).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self).bigEndian) }
        guard (1...limit).contains(length) else { throw ControlError("Invalid frame length.") }
        return try JSONDecoder().decode(type, from: read(length))
    }

    private func read(_ size: Int) throws -> Data {
        var data = Data(count: size)
        try data.withUnsafeMutableBytes { buffer in
            var offset = 0
            while offset < size {
                let count = recv(descriptor, buffer.baseAddress!.advanced(by: offset), size - offset, 0)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw ControlError.closed }
                offset += count
            }
        }
        return data
    }
}
