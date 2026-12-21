import OSLog
import Foundation
import KokoroCoreML

// One connection per engine lifetime. NSXPCConnection serializes messages to this object.
final class SpeechService: NSObject, KokoroProtocol {
    private var engine: KokoroEngine?
    private var root: URL?

    // A live NSXPCConnection alone doesn't prevent idle exit between replies.
    // Each exported service owns one transaction until its client disconnects.
    override init() {
        super.init()
        xpc_transaction_begin()
    }

    deinit { xpc_transaction_end() }

    func render(_ text: String, voice: String, directory: URL, reply: @escaping (Data?) -> Void) {
        guard directory.isFileURL, let choice = KokoroVoice(voice),
              !text.isEmpty, text.utf8.count <= 16_384 else { return reply(nil) }
        // A hung Core ML call must not keep a helper or a mapped model alive indefinitely.
        let watchdog = DispatchWorkItem { _exit(1) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 40, execute: watchdog)
        defer { watchdog.cancel() }
        do {
            if root != directory || engine == nil {
                engine = try KokoroEngine(modelDirectory: directory)
                root = directory
            }
            guard let engine else { return reply(nil) }
            let speed = Float(choice.speed) / 100
            let samples: [Float]
            if choice.secondary != nil {
                guard let style = choice.blendedStyle(from: engine.voiceEmbeddings) else { return reply(nil) }
                samples = try engine.synthesize(text: text, styleVector: style, speed: speed).samples
            } else {
                samples = try engine.synthesize(text: text, voice: choice.primary, speed: speed).samples
            }
            guard !samples.isEmpty, samples.count <= KokoroVoice.maximumSamples,
                  samples.allSatisfy(\.isFinite) else { return reply(nil) }
            reply(samples.withUnsafeBytes { Data($0) })
        } catch {
            Logger().error("Speech synthesis failed: \(error.localizedDescription, privacy: .private)")
            reply(nil)
        }
    }
}

final class Delegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: KokoroProtocol.self)
        connection.exportedObject = SpeechService()
        connection.resume()
        return true
    }
}

let delegate = Delegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
