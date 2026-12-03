import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

#if os(macOS) || os(Linux)
func generate() throws {
    let args = CommandLine.arguments
    guard args.count == 4, let mode = SchemaOutput(rawValue: args[1]) else {
        throw NSError(domain: "usage: spectool swift|c|header|docs input.xml output", code: 1)
    }
    let source = URL(fileURLWithPath: args[2])
    let output = URL(fileURLWithPath: args[3])
    let data = try Data(contentsOf: source)
    let input = try mode == .docs ? XMLWhitespace.preserve(in: data) : data
    let document = try XMLDocument(data: input, options: [
        .nodeLoadExternalEntitiesNever, .nodePreserveWhitespace, .nodePreserveCDATA
    ])
    let contents = try mode.render(document)
    try contents.write(to: output, atomically: true, encoding: .utf8)
}
do { try generate() } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
#endif
