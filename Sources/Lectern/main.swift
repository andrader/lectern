import AppKit
import LecternCore

func describe(_ error: LaunchError) -> String {
    switch error {
    case .unknownFlag(let flag): "unknown option '\(flag)'"
    case .missingValue(let flag): "option '\(flag)' needs a value"
    case .badPage(let value): "invalid page '\(value)' (expected an integer >= 1)"
    case .badQAScript(let detail): "invalid QA script: \(detail)"
    case .unexpectedArgument(let arg): "unexpected argument '\(arg)'"
    case .badWPM(let value): "invalid words per minute '\(value)' (expected a number > 0)"
    case .badMargin(let value): "invalid margin '\(value)' (expected a percentage from 0 to below 100)"
    case .conflictingRemoteFlags: "--remote and --no-remote cannot be used together"
    }
}

let launchOptions: LaunchOptions
do {
    launchOptions = try LaunchOptions.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    printStderr("lectern: \(describe(error))\n\n\(LaunchOptions.usage)")
    exit(2)
}

if launchOptions.showHelp {
    print(LaunchOptions.usage)
    exit(0)
}
if launchOptions.showVersion {
    print(LaunchOptions.versionString)
    exit(0)
}

let application = NSApplication.shared
application.setActivationPolicy(.regular)
let appDelegate = AppDelegate(options: launchOptions)
application.delegate = appDelegate
application.run()
