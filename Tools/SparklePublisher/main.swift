import Foundation

struct CommandError: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

struct ProcessResult {
    let status: Int32
    let data: Data
    var stdout: String { String(data: data, encoding: .utf8) ?? "" }
}

struct PublisherArguments {
    var version: String
    var artifactPath: String
    var releaseNotesPath: String?
}

func usage() {
    let text = """
    Beta releases only. ShipHook exclusively publishes stable releases.
    When gh is authenticated this command creates or updates a GitHub prerelease.

    Usage:
      scripts/publish_sparkle_release.sh <version> <exported-app-or-zip> [release-notes-html] --channel beta
      scripts/publish_sparkle_release.sh --version <version> --artifact <exported-app-or-zip> [--release-notes <release-notes-html>] --channel beta

    Example:
      scripts/publish_sparkle_release.sh 1.0.1 ~/Desktop/SwiftBot.app ~/Desktop/1.0.1.html --channel beta

    Environment:
      SPARKLE_GENERATE_APPCAST   Optional absolute path to generate_appcast
      SPARKLE_PRIVATE_KEY_PATH   Optional Sparkle private key path for --ed-key-file
      SWIFTBOT_ROOT              Optional repo root override
    """
    print(text)
}

func parseArguments(_ rawArgs: [String]) throws -> PublisherArguments {
    var args = rawArgs
    var version = ""
    var artifactPath = ""
    var releaseNotesPath: String?
    var betaRequested = false

    if args.count >= 2, !args[0].hasPrefix("--") {
        version = args.removeFirst()
        artifactPath = args.removeFirst()
        if !args.isEmpty, !args[0].hasPrefix("--") {
            releaseNotesPath = args.removeFirst()
        }
    }

    while !args.isEmpty {
        let flag = args.removeFirst()
        switch flag {
        case "--version":
            guard !args.isEmpty else {
                throw CommandError(message: "Missing value for --version")
            }
            version = args.removeFirst()
        case "--artifact":
            guard !args.isEmpty else {
                throw CommandError(message: "Missing value for --artifact")
            }
            artifactPath = args.removeFirst()
        case "--release-notes":
            guard !args.isEmpty else {
                throw CommandError(message: "Missing value for --release-notes")
            }
            releaseNotesPath = args.removeFirst()
        case "--channel":
            guard !betaRequested, args.first?.lowercased() == "beta" else {
                throw CommandError(message: "Specify --channel beta exactly once. ShipHook owns stable releases.")
            }
            betaRequested = true
            args.removeFirst()
        case "-h", "--help":
            usage()
            exit(0)
        default:
            throw CommandError(message: "Unknown argument: \(flag)")
        }
    }

    guard betaRequested else {
        throw CommandError(message: "Explicit --channel beta required. ShipHook owns stable releases.")
    }
    guard version.wholeMatch(of: /^[0-9][A-Za-z0-9._-]*$/) != nil, !artifactPath.isEmpty else {
        usage()
        throw CommandError(message: "Invalid arguments.")
    }

    return PublisherArguments(
        version: version,
        artifactPath: artifactPath,
        releaseNotesPath: releaseNotesPath
    )
}

@discardableResult
func runProcess(
    _ executable: String,
    _ arguments: [String],
    cwd: URL? = nil,
    captureOutput: Bool = true,
    allowFailure: Bool = false
) throws -> ProcessResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments

    if let cwd {
        process.currentDirectoryURL = cwd
    }

    let output = Pipe()
    if captureOutput {
        process.standardOutput = output
        if allowFailure { process.standardError = output }
    }

    do {
        try process.run()
    } catch {
        throw CommandError(message: "Failed to start \(executable): \(error.localizedDescription)")
    }

    // Drain before waiting so a verbose command cannot block on a full pipe.
    let data = captureOutput ? output.fileHandleForReading.readDataToEndOfFile() : Data()
    process.waitUntilExit()
    guard process.terminationStatus == 0 || allowFailure else {
        throw CommandError(message: "Command failed (\(process.terminationStatus)): \(executable)")
    }
    return ProcessResult(status: process.terminationStatus, data: data)
}

func findExecutable(named name: String) -> String? {
    if name.contains("/") {
        return FileManager.default.isExecutableFile(atPath: name) ? name : nil
    }

    let pathValue = ProcessInfo.processInfo.environment["PATH"] ?? ""
    let paths = pathValue.split(separator: ":").map(String.init)
    for path in paths {
        let candidate = URL(fileURLWithPath: path).appendingPathComponent(name).path
        if FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
    }

    return nil
}

func expandedPath(_ raw: String) -> String {
    (raw as NSString).expandingTildeInPath
}

func absoluteURL(_ raw: String, relativeTo base: URL) -> URL {
    let expanded = expandedPath(raw)
    if expanded.hasPrefix("/") {
        return URL(fileURLWithPath: expanded).standardizedFileURL
    }
    return base.appendingPathComponent(expanded).standardizedFileURL
}

func isDirectory(_ url: URL) -> Bool {
    var isDir = ObjCBool(false)
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
}

func pathExists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
}

func firstNonEmptyLine(_ text: String) -> String? {
    text.split(whereSeparator: \.isNewline)
        .map(String.init)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first(where: { !$0.isEmpty })
}

func parseOwnerRepo(from remoteURL: String) -> (owner: String, repo: String)? {
    let remote = remoteURL.hasSuffix(".git") ? String(remoteURL.dropLast(4)) : remoteURL
    let github = /(?:https:\/\/github\.com\/|git@github\.com:|ssh:\/\/git@github\.com\/)([A-Za-z0-9-]+)\/([A-Za-z0-9_-][A-Za-z0-9_.-]*)/
    guard let match = remote.wholeMatch(of: github) else { return nil }
    return (String(match.1), String(match.2))
}

func findGenerateAppcast(env: [String: String]) throws -> String {
    if let explicitPath = env["SPARKLE_GENERATE_APPCAST"], !explicitPath.isEmpty {
        let expanded = expandedPath(explicitPath)
        if FileManager.default.isExecutableFile(atPath: expanded) {
            return expanded
        }
        throw CommandError(message: "SPARKLE_GENERATE_APPCAST must point to an executable.")
    }

    let derivedData = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Developer/Xcode/DerivedData")

    guard pathExists(derivedData) else {
        throw CommandError(message: "Could not find Sparkle generate_appcast. Set SPARKLE_GENERATE_APPCAST.")
    }

    let findResult = try runProcess(
        "/usr/bin/find",
        [
            derivedData.path,
            "-type", "f",
            "(",
            "-path", "*/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast",
            "-o",
            "-path", "*/SourcePackages/checkouts/Sparkle/generate_appcast",
            ")"
        ],
        allowFailure: true
    )

    if let first = firstNonEmptyLine(findResult.stdout), FileManager.default.isExecutableFile(atPath: first) {
        return first
    }

    throw CommandError(message: "Could not find Sparkle generate_appcast. Set SPARKLE_GENERATE_APPCAST.")
}

func makeArchiveIfNeeded(
    inputURL: URL,
    appName: String,
    version: String,
    releaseArtifactsDir: URL
) throws -> URL {
    if isDirectory(inputURL), inputURL.pathExtension.lowercased() == "app" {
        try FileManager.default.createDirectory(at: releaseArtifactsDir, withIntermediateDirectories: true)
        let outputURL = releaseArtifactsDir.appendingPathComponent("\(appName)-\(version)-beta.zip")
        let staged = releaseArtifactsDir.appendingPathComponent("\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: staged) }

        print("Packaging exported app into \(outputURL.lastPathComponent)...")
        _ = try runProcess(
            "/usr/bin/ditto",
            ["-c", "-k", "--sequesterRsrc", "--keepParent", inputURL.path, staged.path],
            captureOutput: false
        )
        try validateBundleVersionInArchive(staged, version: version)
        if pathExists(outputURL) {
            _ = try FileManager.default.replaceItemAt(outputURL, withItemAt: staged)
        } else {
            try FileManager.default.moveItem(at: staged, to: outputURL)
        }
        return outputURL
    }

    if pathExists(inputURL), inputURL.lastPathComponent.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*\.[zZ][iI][pP]/) != nil {
        try validateBundleVersionInArchive(inputURL, version: version)
        return inputURL
    }

    throw CommandError(message: "Input must be a signed .app bundle or a .zip archive: \(inputURL.path)")
}

func validateBundleVersionInArchive(_ archiveURL: URL, version: String) throws {
    // Match only the outer app, never embedded frameworks or XPC services.
    let listing = try runProcess("/usr/bin/unzip", ["-Z1", archiveURL.path, "*/Contents/Info.plist"])
    let plists = listing.stdout.split(whereSeparator: \.isNewline).filter {
        $0.wholeMatch(of: /[^\/]+\.app\/Contents\/Info\.plist/) != nil
    }
    guard plists.count == 1, let plist = plists.first else {
        throw CommandError(message: "Expected one top-level app bundle in the archive.")
    }
    let result = try runProcess("/usr/bin/unzip", ["-p", archiveURL.path, String(plist)])
    let info = try PropertyListSerialization.propertyList(from: result.data, format: nil) as? [String: Any]
    guard info?["CFBundleIdentifier"] as? String == "com.example.swiftbot" else {
        throw CommandError(message: "Expected a SwiftBot app bundle.")
    }
    guard let build = info?["CFBundleVersion"] as? String,
          build.wholeMatch(of: /[0-9]+(?:\.[0-9]+)*/) != nil,
          info?["CFBundleShortVersionString"] as? String == version else {
        throw CommandError(message: "Expected a numeric build and marketing version \(version) in the archive.")
    }
}

func betaAppcast(from source: URL, downloadURL: String, notesURL: String?) throws -> Data {
    let document = try XMLDocument(contentsOf: source, options: [.nodeLoadExternalEntitiesNever])
    let items = try document.nodes(forXPath: "/rss/channel/item")
    guard items.count == 1, let item = items.first as? XMLElement,
          let enclosure = item.elements(forName: "enclosure").first,
          let url = enclosure.attribute(forName: "url"),
          let signature = enclosure.attribute(forName: "sparkle:edSignature")?.stringValue,
          !signature.isEmpty else {
        throw CommandError(message: "Expected one signed Sparkle item in the generated appcast.")
    }
    url.stringValue = downloadURL
    if let notesURL {
        for existing in item.elements(forName: "sparkle:releaseNotesLink") { existing.detach() }
        item.addChild(XMLElement(name: "sparkle:releaseNotesLink", stringValue: notesURL))
    }
    return document.xmlData(options: [.nodePrettyPrint])
}

func publishReleaseIfPossible(
    ghPath: String?,
    owner: String,
    repo: String,
    tag: String,
    releaseTitle: String,
    archiveURL: URL,
    releaseNotesPath: URL?
) throws {
    guard let ghPath else {
        print("Skipping GitHub Release publish: gh is not installed.")
        return
    }

    let auth = try runProcess(ghPath, ["auth", "status"], allowFailure: true)
    if auth.status != 0 {
        print("Skipping GitHub Release publish: gh is not authenticated.")
        return
    }

    let repoRef = "\(owner)/\(repo)"
    let releaseView = try runProcess(
        ghPath,
        ["release", "view", tag, "--repo", repoRef, "--json", "isPrerelease", "--jq", ".isPrerelease"],
        allowFailure: true
    )

    if releaseView.status != 0 {
        print("Creating GitHub Release \(tag)...")
        var createArgs = ["release", "create", tag, "--repo", repoRef, "--title", releaseTitle]
        if let releaseNotesPath {
            createArgs += ["--notes-file", releaseNotesPath.path]
        } else {
            createArgs += ["--notes", releaseTitle]
        }
        createArgs.append("--prerelease")
        _ = try runProcess(ghPath, createArgs, captureOutput: false)
    } else {
        guard releaseView.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "true" else {
            throw CommandError(message: "Refusing to change a release that is not a prerelease.")
        }
        print("Uploading asset to existing GitHub Release \(tag)...")
    }

    print("Uploading \(archiveURL.lastPathComponent) to GitHub Release \(tag)...")
    _ = try runProcess(
        ghPath,
        [
            "release", "upload", tag, archiveURL.path,
            "--repo", repoRef,
            "--clobber"
        ],
        captureOutput: false
    )
}

func resolveRepoRoot() throws -> URL {
    let env = ProcessInfo.processInfo.environment
    if let override = env["SWIFTBOT_ROOT"], !override.isEmpty {
        return URL(fileURLWithPath: expandedPath(override)).standardizedFileURL
    }

    let result = try runProcess("/usr/bin/git", ["rev-parse", "--show-toplevel"])
    let rootPath = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !rootPath.isEmpty else {
        throw CommandError(message: "Could not determine repository root.")
    }
    return URL(fileURLWithPath: rootPath).standardizedFileURL
}

func main() throws {
    let parsed = try parseArguments(Array(CommandLine.arguments.dropFirst()))
    let version = parsed.version
    let appName = "SwiftBot"
    let currentDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let inputURL = absoluteURL(parsed.artifactPath, relativeTo: currentDir)
    let releaseNotesInputURL: URL? = parsed.releaseNotesPath.map { absoluteURL($0, relativeTo: currentDir) }

    guard pathExists(inputURL) else {
        throw CommandError(message: "Input not found: \(inputURL.path)")
    }

    if let releaseNotesInputURL, !pathExists(releaseNotesInputURL) {
        throw CommandError(message: "Release notes not found: \(releaseNotesInputURL.path)")
    }

    let rootDir = try resolveRepoRoot()
    let websitePublicDir = rootDir.appendingPathComponent("Website/public", isDirectory: true)
    let appcastDir = websitePublicDir.appendingPathComponent("beta", isDirectory: true)
    let appcastPath = appcastDir.appendingPathComponent("appcast.xml")
    let releaseArtifactsDir = rootDir.appendingPathComponent("release-artifacts", isDirectory: true)

    let env = ProcessInfo.processInfo.environment
    let generateAppcastPath = try findGenerateAppcast(env: env)

    let remoteResult = try runProcess("/usr/bin/git", ["-C", rootDir.path, "remote", "get-url", "origin"])
    let remoteURL = remoteResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

    guard let (owner, repo) = parseOwnerRepo(from: remoteURL) else {
        throw CommandError(message: "Could not parse GitHub owner/repo from origin")
    }

    let tag = "v\(version)-beta"
    let releaseTitle = "\(appName) \(version) Beta"
    let archiveURL = try makeArchiveIfNeeded(
        inputURL: inputURL,
        appName: appName,
        version: version,
        releaseArtifactsDir: releaseArtifactsDir
    )

    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("sparkle-publish-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let tempArchiveURL = tempDir.appendingPathComponent(archiveURL.lastPathComponent)
    try FileManager.default.copyItem(at: archiveURL, to: tempArchiveURL)
    try validateBundleVersionInArchive(tempArchiveURL, version: version)
    var generateArgs = [tempDir.path]
    if let privateKeyPath = env["SPARKLE_PRIVATE_KEY_PATH"], !privateKeyPath.isEmpty {
        generateArgs += ["--ed-key-file", expandedPath(privateKeyPath)]
    }
    try runProcess(generateAppcastPath, generateArgs, captureOutput: false)

    let downloadURL = "https://github.com/\(owner)/\(repo)/releases/download/\(tag)/\(archiveURL.lastPathComponent)"
    let notes = try releaseNotesInputURL.map { try Data(contentsOf: $0) }
    let notesURL = notes.map { _ in "https://swiftbot.dev/beta/release-notes/\(version).html" }
    let feed = try betaAppcast(
        from: tempDir.appendingPathComponent("appcast.xml"),
        downloadURL: downloadURL,
        notesURL: notesURL
    )

    try publishReleaseIfPossible(
        ghPath: findExecutable(named: "gh"),
        owner: owner,
        repo: repo,
        tag: tag,
        releaseTitle: releaseTitle,
        archiveURL: tempArchiveURL,
        releaseNotesPath: releaseNotesInputURL
    )

    try FileManager.default.createDirectory(at: appcastDir, withIntermediateDirectories: true)
    if let notes {
        let notesDir = appcastDir.appendingPathComponent("release-notes", isDirectory: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        try notes.write(to: notesDir.appendingPathComponent("\(version).html"), options: .atomic)
    }
    try feed.write(to: appcastPath, options: .atomic)
    print("Updated beta feed: \(appcastPath.path)")
    print("Verify the prerelease asset at \(downloadURL) before committing Website/public/beta/.")
    if let notesURL { print("Release notes URL: \(notesURL)") }
}

do {
    try main()
} catch {
    fputs("Error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
