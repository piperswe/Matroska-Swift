import Foundation
import ToolSupport

exit(MatroskaCommand.run("ebmltree", arguments: Array(CommandLine.arguments.dropFirst())))
