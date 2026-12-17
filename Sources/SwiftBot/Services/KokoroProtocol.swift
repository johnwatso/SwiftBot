import Foundation

// The service and the host have different Swift module names.
@objc(SwiftBotSpeechProtocol)
protocol KokoroProtocol {
    func render(_ text: String, voice: String, directory: URL, reply: @escaping (Data?) -> Void)
}

struct KokoroVoice: Sendable {
    static let prefix = "kokoro:"
    static let groups: [(title: String, names: [String])] = [
        ("US · Female", ["af_alloy", "af_aoede", "af_bella", "af_heart", "af_jessica", "af_kore", "af_nicole", "af_nova", "af_river", "af_sarah", "af_sky"]),
        ("US · Male", ["am_adam", "am_echo", "am_eric", "am_fenrir", "am_liam", "am_michael", "am_onyx", "am_puck", "am_santa"]),
        ("UK · Female", ["bf_alice", "bf_emma", "bf_isabella", "bf_lily"]),
        ("UK · Male", ["bm_daniel", "bm_fable", "bm_george", "bm_lewis"])
    ]
    static let voices = groups.flatMap { $0.names }
    static let speeds = Array(stride(from: 75, through: 150, by: 5))
    static let weights = Array(stride(from: 10, through: 90, by: 10))

    // Keep plain voice IDs unchanged. The optional suffixes encode the second
    // voice's percentage and speed, e.g. af_heart+af_bella@30~110.
    var primary: String
    var secondary: String?
    var weight = 50
    var speed = 100

    var name: String {
        primary + (secondary.map { "+\($0)@\(weight)" } ?? "") + (speed == 100 ? "" : "~\(speed)")
    }

    init?(_ name: String) {
        guard name.utf8.count <= 64 else { return nil }
        let parts = name.components(separatedBy: "~")
        let pair = parts[0].components(separatedBy: "+")
        guard Self.voices.contains(pair[0]) else { return nil }
        primary = pair[0]
        if pair.count == 2 {
            let mix = pair[1].components(separatedBy: "@")
            guard mix.count == 2, Self.voices.contains(mix[0]), mix[0] != primary,
                  let percent = Int(mix[1]), Self.weights.contains(percent) else { return nil }
            secondary = mix[0]
            weight = percent
        }
        if parts.count == 2 {
            guard let value = Int(parts[1]), Self.speeds.contains(value) else { return nil }
            speed = value
        }
        guard self.name == name else { return nil }
    }

    func blendedStyle(from voices: [(name: String, embedding: [Float])]) -> [Float]? {
        guard let secondary,
              let first = voices.first(where: { $0.name == primary })?.embedding,
              let second = voices.first(where: { $0.name == secondary })?.embedding,
              first.count == 256, second.count == first.count else { return nil }
        let fraction = Float(weight) / 100
        return zip(first, second).map { $0 * (1 - fraction) + $1 * fraction }
    }

    static let maximumSamples = 24_000 * 180

    static func label(_ name: String) -> String {
        let region = name.hasPrefix("b") ? "UK" : "US"
        return "\(name.dropFirst(3).capitalized) (Kokoro · \(region))"
    }
}
