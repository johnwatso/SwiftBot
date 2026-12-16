import Foundation
import KokoroCoreML

// One connection per engine lifetime. NSXPCConnection serializes messages to this object.
final class SpeechService: NSObject, KokoroProtocol {
    private var engine: KokoroEngine?
    private var root: URL?

    func render(_ text: String, voice: String, directory: URL, reply: @escaping (Data?) -> Void) {
        guard directory.isFileURL, KokoroVoice.voices.contains(voice),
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
            guard let samples = try engine?.synthesize(text: text, voice: voice).samples,
                  !samples.isEmpty, samples.count <= KokoroVoice.maximumSamples,
                  samples.allSatisfy(\.isFinite) else { return reply(nil) }
            reply(samples.withUnsafeBytes { Data($0) })
        } catch {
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
