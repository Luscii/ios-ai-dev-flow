import DevFlow
import DevFlowApple
import Foundation

// The framework's own command-line tool, with the engine's commands and the Apple platform's: dev <command>
// [options]. A project's thin package registers the same, plus its own.
exit(Tool.main(CommandLine.arguments.dropFirst().map(\.self), commands: Tool.commands + Apple.commands))
