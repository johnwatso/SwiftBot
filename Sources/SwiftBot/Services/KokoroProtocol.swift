import Foundation

// The service and the host have different Swift module names.
@objc(SwiftBotSpeechProtocol)
protocol KokoroProtocol {
    func render(_ text: String, voice: String, directory: URL, reply: @escaping (Data?) -> Void)
}

enum KokoroVoice {
    static let prefix = "kokoro:"
    static let voices = ["af_heart", "af_bella", "am_michael", "am_adam", "bf_emma", "bm_george", "bm_fable"]
    static let maximumSamples = 24_000 * 180

    static func label(_ name: String) -> String {
        let region = name.hasPrefix("b") ? "UK" : "US"
        return "\(name.dropFirst(3).capitalized) (Kokoro · \(region))"
    }
}
