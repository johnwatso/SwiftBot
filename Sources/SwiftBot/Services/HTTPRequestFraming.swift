import Foundation
import Network

/// The loopback, SwiftMesh and TLS listeners accept fixed-length HTTP/1.x
/// requests. Keep a single interpretation of their wire boundaries. The TLS
/// handler may process a subsequent frame, NWConnection serves just one.
enum HTTPRequestFraming {
    struct Frame {
        let request: Data
        let remainder: Data
        let connectionClose: Bool
    }

    enum Result {
        case incomplete
        case invalid
        case frame(Frame)
    }

    static func extract(_ buffer: Data, limit: Int) -> Result {
        guard buffer.count <= limit else { return .invalid }
        guard let separator = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            return buffer.count < limit ? .incomplete : .invalid
        }
        guard let headers = String(data: buffer[..<separator.lowerBound], encoding: .utf8) else {
            return .invalid
        }
        let lines = headers.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let first = lines.first, first.hasSuffix(" HTTP/1.1") || first.hasSuffix(" HTTP/1.0"),
              lines.allSatisfy({ !$0.utf8.contains { $0 < 32 && $0 != 9 || $0 == 127 } })
        else { return .invalid }

        var length: Int?
        var close: Bool?
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex,
                  line[..<colon].utf8.allSatisfy(isHTTPTokenByte) else { return .invalid }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            switch line[..<colon].lowercased() {
            case "transfer-encoding":
                return .invalid
            case "content-length":
                guard length == nil, !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
                      let count = Int(value), count <= limit - (separator.upperBound - buffer.startIndex)
                else { return .invalid }
                length = count
            case "connection":
                close = close == true || value.lowercased().contains("close")
            default:
                break
            }
        }
        let end = separator.upperBound + (length ?? 0)
        guard buffer.endIndex >= end else { return .incomplete }
        return .frame(Frame(
            request: buffer.subdata(in: buffer.startIndex..<end),
            remainder: buffer.subdata(in: end..<buffer.endIndex),
            connectionClose: close ?? first.hasSuffix(" HTTP/1.0")
        ))
    }

    /// Cancelling the task alone does not wake an outstanding Network read.
    /// Cancel the connection before the group waits for that child to finish.
    static func read(from connection: NWConnection, limit: Int, timeout: TimeInterval) async throws -> Data {
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Data.self) { group in
                group.addTask {
                    var buffer = Data()
                    while true {
                        let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, error in
                                if let error {
                                    continuation.resume(throwing: error)
                                } else {
                                    continuation.resume(returning: data ?? Data())
                                }
                            }
                        }
                        guard !chunk.isEmpty else { throw NWError.posix(.EPROTO) }
                        buffer.append(chunk)
                        switch extract(buffer, limit: limit) {
                        case .invalid: throw NWError.posix(.EPROTO)
                        case .incomplete: continue
                        case .frame(let frame):
                            guard frame.remainder.isEmpty else { throw NWError.posix(.EPROTO) }
                            return frame.request
                        }
                    }
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeout))
                    connection.cancel()
                    throw NWError.posix(.ETIMEDOUT)
                }
                defer { group.cancelAll() }
                guard let request = try await group.next() else { throw CancellationError() }
                return request
            }
        } onCancel: {
            connection.cancel()
        }
    }
}

private func isHTTPTokenByte(_ byte: UInt8) -> Bool {
    switch byte {
    case 48...57, 65...90, 97...122: true
    default: "!#$%&'*+-.^_`|~".utf8.contains(byte)
    }
}

/// URLSession combines repeated Set-Cookie headers. Preserve their attributes
/// verbatim, including SameSite, and leave commas inside Expires dates alone.
enum HTTPResponseCookies {
    static func fields(from combined: String?) -> [String] {
        guard let combined, !combined.utf8.contains(13), !combined.utf8.contains(10) else { return [] }
        var fields: [String] = []
        var start = combined.startIndex
        var quoted = false
        for index in combined.indices {
            if combined[index] == "\"" { quoted.toggle() }
            guard !quoted, combined[index] == "," else { continue }
            let suffix = combined[combined.index(after: index)...].drop { $0 == " " || $0 == "\t" }
            let name = suffix.utf8.prefix(while: isHTTPTokenByte)
            guard !name.isEmpty, suffix.utf8[name.endIndex...].first == 61 else { continue }
            fields.append(String(combined[start..<index]))
            start = suffix.startIndex
        }
        if start < combined.endIndex { fields.append(String(combined[start...])) }
        return fields
    }
}
