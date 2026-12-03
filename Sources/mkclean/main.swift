import Foundation
import ToolSupport

exit(MatroskaCommand.run("mkclean", arguments: Array(CommandLine.arguments.dropFirst())))
