import Foundation
import ToolSupport

exit(MatroskaCommand.run("mkparts", arguments: Array(CommandLine.arguments.dropFirst())))
