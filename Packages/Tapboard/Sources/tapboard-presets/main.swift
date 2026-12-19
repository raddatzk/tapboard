import Foundation
import Profiles

// Writes or checks `presets/index.json`, the catalog the app downloads (presets/README.md).
//   swift run tapboard-presets [write|check] [presets folder]
let arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.first ?? "write"
let folder = URL(fileURLWithPath: arguments.dropFirst().first ?? "../../presets").standardizedFileURL
let indexFile = folder.appending(path: "index.json")

do {
    let data = try PresetIndex.build(from: folder).encoded()
    for note in PresetIndex.layoutNotes(in: folder) { FileHandle.standardError.write(Data("note: \(note)\n".utf8)) }
    switch command {
    case "write":
        try data.write(to: indexFile, options: .atomic)
        print("Wrote \(indexFile.path)")
    case "check":
        guard (try? Data(contentsOf: indexFile)) == data else {
            FileHandle.standardError.write(Data("index.json is out of date: run `make presets`\n".utf8))
            exit(1)
        }
        print("index.json is up to date")
    default:
        FileHandle.standardError.write(Data("usage: tapboard-presets [write|check] [folder]\n".utf8))
        exit(2)
    }
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
