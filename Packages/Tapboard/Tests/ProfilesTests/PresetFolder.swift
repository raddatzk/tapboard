import Foundation
import Profiles

/// The repository's `presets/` folder, read by the tests the way the app reads its copy.
enum PresetFolder {
    static let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "presets")

    /// Profile paths relative to the folder, e.g. `davinci-resolve/davinci-resolve.yaml`.
    static var profilePaths: [String] {
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return folders.sorted().filter { !$0.hasPrefix("_") }.compactMap { folder in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: url.appending(path: folder).path)) ?? []
            return names.sorted().first { $0.hasSuffix(".yaml") }.map { "\(folder)/\($0)" }
        }
    }

    static func profile(_ path: String) throws -> Profile {
        let file = url.appending(path: path)
        return try Profile(yaml: String(contentsOf: file, encoding: .utf8), file: file)
    }
}
