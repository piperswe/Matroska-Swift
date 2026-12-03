import Foundation
import ToolSupport

exit(MatroskaCommand.run("mkvtree", arguments: Array(CommandLine.arguments.dropFirst())))
