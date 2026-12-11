import Foundation

/// Protocol for models that require deep validation of their fields to prevent
/// logic injection or unsafe operations (e.g. hitting internal network via webhooks).
protocol Validatable {
    func validate() throws
}

enum ValidationError: Error, LocalizedError {
    case invalidValue(String)
    case unsafeURL(String)
    case outOfRange(String, min: Double, max: Double)

    var errorDescription: String? {
        switch self {
        case .invalidValue(let msg):
            return "Invalid value: \(msg)"
        case .unsafeURL(let url):
            return "Unsafe URL: \(url). Only HTTPS URLs are allowed, and loopback/internal addresses are forbidden."
        case .outOfRange(let field, let min, let max):
            return "Field '\(field)' is out of range. Must be between \(min) and \(max)."
        }
    }
}

extension Validatable {
    /// Validates that a URL is HTTPS and targets a globally routable host (blocking
    /// loopback, private LAN, link-local, CGNAT, multicast, `.local`, and embedded credentials).
    func validateSecureURL(_ urlString: String?) throws {
        guard let urlString = urlString?.trimmingCharacters(in: .whitespacesAndNewlines), !urlString.isEmpty else { return }
        do {
            _ = try OutboundURLValidator.validatePublicHTTPSURL(urlString, resolveDNS: false)
        } catch OutboundURLValidator.Error.malformedURL {
            throw ValidationError.invalidValue("Malformed URL: \(urlString)")
        } catch {
            throw ValidationError.unsafeURL(urlString)
        }
    }
}
