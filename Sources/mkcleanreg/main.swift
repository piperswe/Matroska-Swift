// Regression manifest protocol based on mkcleanreg.py, copyright 2022 Matroska. ISC.
import Foundation

#if os(macOS) || os(Linux)
struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}
func run(_ executable: String, _ args: [String], capture: Bool = false) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = [executable] + args
    let pipe = Pipe()
    if capture { process.standardOutput = pipe }
    try process.run()
    let output = capture ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw Failure("\(executable) exited \(process.terminationStatus)") }
    return String(decoding: output, as: UTF8.self)
}
func regression() throws -> Int32 {
    var args = CommandLine.arguments.dropFirst().makeIterator()
    let manager = FileManager.default
    let binaryDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    var clean = binaryDir.appendingPathComponent("mkclean").path
    var validate = binaryDir.appendingPathComponent("mkvalidator").path
    var corpus = URL(fileURLWithPath: manager.currentDirectoryPath)
    var manifest = Bundle.module.url(forResource: "regression", withExtension: "mkc", subdirectory: "Resources")!
    var keep = false, quiet = false, generate = false
    while let arg = args.next() {
        switch arg {
        case "--keep": keep = true
        case "--quiet": quiet = true
        case "--generate": generate = true
        case "--version": print("mkcleanreg 1"); return 0
        case "--help":
            print("mkcleanreg [manifest.mkc] [--corpus directory] [--mkclean path] [--mkvalidator path] [--quiet] [--keep] [--generate]")
            return 0
        case "--corpus", "--mkclean", "--mkvalidator":
            guard let path = args.next() else { throw Failure("Missing argument to \(arg)") }
            switch arg {
            case "--corpus": corpus = URL(fileURLWithPath: path)
            case "--mkclean": clean = path
            default: validate = path
            }
        default:
            guard !arg.hasPrefix("--") else { throw Failure("Unknown option \(arg)") }
            manifest = URL(fileURLWithPath: arg)
        }
    }
    let directory = manager.temporaryDirectory.appendingPathComponent("mkcleanreg-" + UUID().uuidString)
    try manager.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { if !keep { try? manager.removeItem(at: directory) } }
    if keep { print("Outputs in \(directory.path)") }
    var total = 0, passed = 0, missing = Set<String>()
    for line in try String(contentsOf: manifest, encoding: .utf8).split(whereSeparator: \.isNewline) {
        guard !line.hasPrefix("#"), line.contains("\"") else { continue }
        let fields = line.components(separatedBy: "\"")
        guard fields.count == 5 else { throw Failure("Malformed regression row \(total + 1)") }
        let file = fields[1], flags = fields[3].split(separator: " ").map(String.init)
        let values = fields[4].split(whereSeparator: \.isWhitespace)
        guard values.count == 2, let size = UInt64(values[0]), values[1].count == 32 else { throw Failure("Invalid expected size or MD5") }
        total += 1
        let src = corpus.appendingPathComponent(file), dest = directory.appendingPathComponent("\(total).mkv")
        guard manager.fileExists(atPath: src.path) else { missing.insert(file); continue }
        do {
            try _ = run(clean, ["--regression"] + (quiet ? ["--quiet"] : []) + flags + [src.path, dest.path])
            let actualSize = (try manager.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.uint64Value
            if !generate {
                guard actualSize == size else { throw Failure("expected \(size) bytes, got \(actualSize ?? 0)") }
                let validatorFlags = (quiet || flags.contains("--remux") ? ["--no-warn"] : []) +
                    (quiet ? ["--quiet"] : []) + (flags.contains("--live") ? ["--live"] : [])
                try _ = run(validate, validatorFlags + [dest.path])
            }
            #if os(macOS)
            let digest = try run("/sbin/md5", ["-q", dest.path], capture: true).trimmingCharacters(in: .whitespacesAndNewlines)
            #else
            let digest = try run("md5sum", [dest.path], capture: true).split(separator: " ").first.map(String.init) ?? ""
            #endif
            if generate { print("\"\(file)\" \"\(fields[3])\" \(actualSize ?? 0) \(digest)") }
            else if digest != values[1] { throw Failure("expected MD5 \(values[1]), got \(digest)") }
            passed += 1
            if !keep { try manager.removeItem(at: dest) }
        } catch { FileHandle.standardError.write(Data("Row \(total), \(file) \(fields[3]): \(error)\n".utf8)) }
    }
    for file in missing.sorted() { FileHandle.standardError.write(Data("Missing input: \(file)\n".utf8)) }
    FileHandle.standardError.write(Data("\(passed)/\(total) cases \(generate ? "generated" : "passed"); \(missing.count) missing inputs\n".utf8))
    return total > 0 && total == passed ? 0 : 1
}
do { exit(try regression()) } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
#endif
