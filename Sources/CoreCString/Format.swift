import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum CoreString {
    /// The format and argument types must agree, as for printf.
    public static func format(_ format: String, _ arguments: CVarArg...) -> String {
        withVaList(arguments) { ptr in
            var buffer: UnsafeMutablePointer<CChar>?
            guard vasprintf(&buffer, format, ptr) >= 0, let buffer else { return "" }
            defer { free(buffer) }
            return String(cString: buffer)
        }
    }
}
