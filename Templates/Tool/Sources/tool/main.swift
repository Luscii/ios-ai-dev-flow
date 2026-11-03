import DevFlow
import DevFlowApple
import Foundation

// The project's command-line tool, with the framework's commands and the project's own: dev <command>
// [options]. Scripts/dev builds it on first use.
exit(Tool.main(CommandLine.arguments.dropFirst().map(\.self), commands: Tool.commands + Apple.commands))
