import Foundation
import ToolSupport

exit(MatroskaCommand.run("mkvalidator", arguments: Array(CommandLine.arguments.dropFirst())))
