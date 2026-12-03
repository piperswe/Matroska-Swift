import Foundation
import Matroska2
import CoreC

public enum MatroskaCommand {
    public static func run(_ command: String, arguments: [String],
                           stdout: (String) -> Void = { FileHandle.standardOutput.write(Data($0.utf8)) },
                           stderr: (String) -> Void = { FileHandle.standardError.write(Data($0.utf8)) }) -> Int32 {
        let args = arguments
        let switches = command == "mkparts" ? args.map { $0.lowercased() } : args
        if command == "mkparts" {
            for argument in args.dropLast() where !["--quiet", "--split", "--help", "--version"].contains(argument.lowercased()) {
                stderr("Unknown parameter '\(argument)'\r\n")
            }
        }
        if let help = helpMessages[command] {
            if args.isEmpty || switches.contains("--help") { stderr(help); return -1 }
            if switches.contains("--version") { stderr(String(help.prefix { $0 != "\r" && $0 != "\r\n" }) + "\r\n"); return 0 }
        }
        do {
            switch command {
            case "mkvtree", "ebmltree":
                let mkv = command == "mkvtree"
                let positions = args.count == 2 && args.first == "--pos" && mkv
                guard args.count == 1 || positions else {
                    stderr(mkv ? "Usage: mkvtree --pos [matroska_file]\r\nOptions:\r\n  --pos     output the position of elements\r\n"
                               : "Usage: ebmltree [ebml_file]\r\n")
                    return 1
                }
                let path = args.last!
                guard let source = try? FileSource(URL(fileURLWithPath: path)) else {
                    stderr("error: \(command) cannot open file \"\(path)\"\r\n")
                    return 0
                }
                try printTree(source: source, matroska: mkv, positions: positions, emit: stdout)
            case "mkvalidator", "mkparts":
                let path = args.last!, url = URL(fileURLWithPath: path)
                guard let file = try? FileSource(url) else { stderr("Could not open file \"\(path)\" for reading\r\n"); return -2 }
                if command == "mkvalidator" {
                    var options = ValidationOptions()
                    options.live = args.contains("--live")
                    options.warnings = !args.contains("--no-warn")
                    options.quick = args.contains("--quick")
                    options.divX = args.contains("--divx")
                    guard let top = try? EBMLReader(file).header(at: 0, before: file.length), top.id == Schema.header else {
                        stderr("\rERR003: EBML head not found! Are you sure it's a matroska/webm file?\r\n")
                        return -3
                    }
                    if options.quick, let issue = try MatroskaDocument.firstMetadataDiagnostic(in: file, options: options) {
                        stderr("\r" + issue.description + "\r\n")
                        return -Int32(issue.code)
                    }
                    let doc = try MatroskaDocument(file, recovering: true, cacheBlockPrefixes: true)
                    let issues = try doc.validate(options)
                    for issue in issues { stderr("\r" + issue.description + "\r\n") }
                    if options.quick, let issue = issues.first { return -Int32(issue.code) }
                    let status = issues.reduce(Int32(0)) { $1.severity == .error ? $0 | -Int32($1.code) : $0 }
                    if !args.contains("--quiet") {
                        let segment = doc.roots.first { $0.id == 0x18538067 }
                        if status == 0 {
                            stderr("\rmkvalidator 0.6.0: the file appears to be valid\r\n")
                            if args.contains("--details"), let segment {
                                try printTrackRates(document: doc, segment: segment, emit: stderr)
                            }
                        }
                        stderr("\r\tfile \"\(path)\"\r\n")
                        if let info = segment?[0x1549A966] {
                            let names = try [doc.text(info[0x4D80]), doc.text(info[0x5741])].compactMap { $0 }.filter { !$0.isEmpty }
                            stderr("\r\tcreated with \(names.isEmpty ? "<unknown>" : names.joined(separator: " / "))\r\n")
                        }
                    }
                    return status
                }
                guard switches.contains("--split") else {
                    stderr("Only the --split option is supported for the moment\r\n")
                    return -3
                }
                return try splitParts(file: file, url: url, path: path, quiet: switches.contains("--quiet"), emit: stderr)
            case "mkclean": try clean(arguments: args, diagnostic: stderr)
            default: return 1
            }
            return 0
        } catch let failure as CleanerFailure {
            stderr(failure.message + "\r\n")
            return failure.code
        } catch { stderr("\(command): \(error)\r\n"); return 1 }
    }
}
