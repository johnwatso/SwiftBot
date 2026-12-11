import Darwin
import Foundation

/// Reusable outbound URL validator and no-redirect URLSession delegate to prevent
/// Server-Side Request Forgery (SSRF) into loopback, private LAN, link-local, and
/// cloud/host metadata endpoints.
enum OutboundURLValidator {
    enum Error: Swift.Error, LocalizedError, Equatable {
        case malformedURL(String)
        case unsupportedScheme(String)
        case credentialsNotAllowed
        case unsupportedPort(Int)
        case forbiddenHost(String)
        case forbiddenResolvedAddress(String)
        case resolutionFailed(String)
        case invalidRelativePath(String)

        var errorDescription: String? {
            switch self {
            case .malformedURL(let raw):
                return "Malformed URL: \(raw)"
            case .unsupportedScheme(let scheme):
                return "Unsupported URL scheme '\(scheme)'. Only HTTPS is allowed."
            case .credentialsNotAllowed:
                return "Embedded credentials in outbound URLs are not allowed."
            case .unsupportedPort(let port):
                return "Outbound port \(port) is not permitted."
            case .forbiddenHost(let host):
                return "Outbound host '\(host)' is not permitted."
            case .forbiddenResolvedAddress(let host):
                return "Outbound host '\(host)' resolved to a non-public address."
            case .resolutionFailed(let host):
                return "Could not resolve outbound host '\(host)'."
            case .invalidRelativePath(let path):
                return "Relative API path '\(path)' is invalid or attempts to override the host."
            }
        }
    }

    /// Validates that a raw URL string is a public HTTPS URL.
    /// Set `resolveDNS: true` immediately before making a network connection to defend
    /// against DNS records pointing to loopback/RFC1918/link-local addresses.
    @discardableResult
    static func validatePublicHTTPSURL(
        _ raw: String,
        allowedPorts: Set<Int> = [443],
        resolveDNS: Bool = false
    ) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else {
            throw Error.malformedURL(raw)
        }
        return try validatePublicHTTPSURL(url, allowedPorts: allowedPorts, resolveDNS: resolveDNS)
    }

    /// Validates that a `URL` is a public HTTPS URL targeting a globally routable host.
    @discardableResult
    static func validatePublicHTTPSURL(
        _ url: URL,
        allowedPorts: Set<Int> = [443],
        resolveDNS: Bool = false
    ) throws -> URL {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            throw Error.malformedURL(url.absoluteString)
        }
        let scheme = components.scheme?.lowercased() ?? ""
        guard scheme == "https" else {
            throw Error.unsupportedScheme(scheme)
        }
        if components.user != nil || components.password != nil {
            throw Error.credentialsNotAllowed
        }
        if let port = components.port, !allowedPorts.contains(port) {
            throw Error.unsupportedPort(port)
        }
        guard let rawHost = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawHost.isEmpty else {
            throw Error.malformedURL(url.absoluteString)
        }

        let host = normalizeHost(rawHost)
        if isForbiddenHostname(host) {
            throw Error.forbiddenHost(rawHost)
        }

        // Check IPv4/IPv6 literals directly (including numeric/hex/octal IPv4 forms).
        if let isGlobal = checkIPLiteralIsGloballyRoutable(host) {
            guard isGlobal else {
                throw Error.forbiddenHost(rawHost)
            }
            return url
        }

        if resolveDNS {
            try validateResolvedAddresses(for: host)
        }

        return url
    }

    /// Resolves a relative API path against an already-validated base URL, refusing any
    /// input that tries to override the scheme, host, port, or userinfo.
    static func validatedRelativeURL(baseURL: URL, relativePath: String) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return baseURL.appendingPathComponent("api.php")
        }
        if trimmed.contains("://") || trimmed.hasPrefix("//") || trimmed.contains("\\") {
            throw Error.invalidRelativePath(trimmed)
        }
        guard let resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL,
              resolved.scheme?.lowercased() == baseURL.scheme?.lowercased(),
              resolved.host?.lowercased() == baseURL.host?.lowercased(),
              resolved.port == baseURL.port,
              resolved.user == nil, resolved.password == nil else {
            throw Error.invalidRelativePath(trimmed)
        }
        return resolved
    }

    /// Returns a URLSession configured to block all HTTP redirects.
    static func makeNoRedirectSession(timeoutInterval: TimeInterval = 15) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutInterval
        config.timeoutIntervalForResource = max(timeoutInterval * 2, 30)
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        return URLSession(configuration: config, delegate: NoRedirectURLSessionDelegate.shared, delegateQueue: nil)
    }

    // MARK: - Host & IP Inspection

    private static func normalizeHost(_ rawHost: String) -> String {
        var host = rawHost.lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if let zoneIndex = host.firstIndex(of: "%") {
            host = String(host[..<zoneIndex])
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        return host
    }

    private static func isForbiddenHostname(_ host: String) -> Bool {
        if host.isEmpty { return true }
        if host == "localhost"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host.hasSuffix(".localdomain")
            || host.hasSuffix(".internal")
            || host.hasSuffix(".home.arpa")
            || host == "metadata.google.internal" {
            return true
        }
        // Reject hosts containing whitespace or control characters.
        if host.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }) {
            return true
        }
        return false
    }

    /// Returns `nil` if `host` is not an IP literal; otherwise returns `true` iff globally routable.
    static func checkIPLiteralIsGloballyRoutable(_ host: String) -> Bool? {
        var v4 = in_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            return isGloballyRoutableIPv4(UInt32(bigEndian: v4.s_addr))
        }

        // Catch alternate IPv4 notations like `127.1`, `0x7f000001`, `2130706433`, `0177.0.0.1`
        // that `inet_aton` accepts even when `inet_pton` rejects them.
        if host.allSatisfy({ $0.isNumber || $0 == "." || $0 == "x" || ($0 >= "a" && $0 <= "f") }),
           inet_aton(host, &v4) == 1 {
            return isGloballyRoutableIPv4(UInt32(bigEndian: v4.s_addr))
        }

        var v6 = in6_addr()
        if inet_pton(AF_INET6, host, &v6) == 1 {
            return isGloballyRoutableIPv6(v6)
        }

        return nil
    }

    private static func validateResolvedAddresses(for host: String) throws {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM

        var result: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, nil, &hints, &result)
        guard status == 0, let first = result else {
            throw Error.resolutionFailed(host)
        }
        defer { freeaddrinfo(first) }

        var sawAddress = false
        var current: UnsafeMutablePointer<addrinfo>? = first
        while let entry = current {
            guard let sockaddr = entry.pointee.ai_addr else {
                current = entry.pointee.ai_next
                continue
            }
            switch Int32(sockaddr.pointee.sa_family) {
            case AF_INET:
                sawAddress = true
                let v4 = sockaddr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
                }
                if !isGloballyRoutableIPv4(v4) {
                    throw Error.forbiddenResolvedAddress(host)
                }
            case AF_INET6:
                sawAddress = true
                let v6 = sockaddr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                    $0.pointee.sin6_addr
                }
                if !isGloballyRoutableIPv6(v6) {
                    throw Error.forbiddenResolvedAddress(host)
                }
            default:
                break
            }
            current = entry.pointee.ai_next
        }

        guard sawAddress else {
            throw Error.resolutionFailed(host)
        }
    }

    static func isGloballyRoutableIPv4(_ ip: UInt32) -> Bool {
        // 0.0.0.0/8 ("this network")
        if (ip & 0xFF00_0000) == 0x0000_0000 { return false }
        // 10.0.0.0/8 (RFC 1918)
        if (ip & 0xFF00_0000) == 0x0A00_0000 { return false }
        // 100.64.0.0/10 (CGNAT / Tailscale)
        if (ip & 0xFFC0_0000) == 0x6440_0000 { return false }
        // 127.0.0.0/8 (loopback)
        if (ip & 0xFF00_0000) == 0x7F00_0000 { return false }
        // 169.254.0.0/16 (link-local & cloud metadata)
        if (ip & 0xFFFF_0000) == 0xA9FE_0000 { return false }
        // 172.16.0.0/12 (RFC 1918)
        if (ip & 0xFFF0_0000) == 0xAC10_0000 { return false }
        // 192.0.0.0/24 (IETF protocol assignments)
        if (ip & 0xFFFF_FF00) == 0xC000_0000 { return false }
        // 192.0.2.0/24 (TEST-NET-1)
        if (ip & 0xFFFF_FF00) == 0xC000_0200 { return false }
        // 192.168.0.0/16 (RFC 1918)
        if (ip & 0xFFFF_0000) == 0xC0A8_0000 { return false }
        // 198.18.0.0/15 (benchmarking)
        if (ip & 0xFFFE_0000) == 0xC612_0000 { return false }
        // 198.51.100.0/24 (TEST-NET-2)
        if (ip & 0xFFFF_FF00) == 0xC633_6400 { return false }
        // 203.0.113.0/24 (TEST-NET-3)
        if (ip & 0xFFFF_FF00) == 0xCB00_7100 { return false }
        // 224.0.0.0/4 (multicast) & 240.0.0.0/4 (reserved / broadcast)
        if (ip & 0xE000_0000) == 0xE000_0000 { return false }
        return true
    }

    static func isGloballyRoutableIPv6(_ addr: in6_addr) -> Bool {
        var copy = addr
        let bytes = withUnsafeBytes(of: &copy) { Array($0) }
        guard bytes.count == 16 else { return false }

        // :: (unspecified) and ::1 (loopback)
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && (bytes[15] == 0 || bytes[15] == 1) {
            return false
        }
        // ::ffff:0:0/96 (IPv4-mapped IPv6)
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            let v4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
            return isGloballyRoutableIPv4(v4)
        }
        // 64:ff9b::/96 (NAT64 well-known prefix)
        if bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xFF && bytes[3] == 0x9B
            && bytes[4..<12].allSatisfy({ $0 == 0 }) {
            let v4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
            return isGloballyRoutableIPv4(v4)
        }
        // fc00::/7 (Unique Local Address)
        if (bytes[0] & 0xFE) == 0xFC { return false }
        // fe80::/10 (Link-Local)
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return false }
        // ff00::/8 (Multicast)
        if bytes[0] == 0xFF { return false }
        // 100::/64 (Discard-Only)
        if bytes[0] == 0x01 && bytes[1] == 0x00 && bytes[2..<8].allSatisfy({ $0 == 0 }) { return false }
        // 2001:db8::/32 (Documentation)
        if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0D && bytes[3] == 0xB8 { return false }
        // 2001::/32 (Teredo) and 2002::/16 (6to4)
        if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x00 && bytes[3] == 0x00 { return false }
        if bytes[0] == 0x20 && bytes[1] == 0x02 { return false }
        return true
    }
}

/// URLSessionTaskDelegate that refuses all HTTP redirects so outbound requests cannot
/// be bounced from a public HTTPS host to an internal/loopback or plaintext HTTP target.
final class NoRedirectURLSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = NoRedirectURLSessionDelegate()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
