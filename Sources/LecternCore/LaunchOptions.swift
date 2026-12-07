import Foundation

public enum LaunchError: Error, Equatable, Sendable {
    case unknownFlag(String)
    case missingValue(String)
    case badPage(String)
    case badQAScript(String)
    case unexpectedArgument(String)
    case badWPM(String)
    case badMargin(String)
    case conflictingRemoteFlags
}

public struct LaunchOptions: Equatable, Sendable {
    public var pdfPath: String?
    public var windowed: Bool
    /// 1-based start page.
    public var page: Int?
    public var qaScript: [QAStep]?
    public var qaOut: URL?
    public var qaQuitWhenDone: Bool
    public var showHelp: Bool
    public var showVersion: Bool
    /// `--timings`: write the slide timings CSV for this run, whatever the stored menu preference says.
    public var timings: Bool
    /// `--no-reload`: do not watch the PDF and its pdfpc file for changes on disk (watching is on by default).
    public var noReload: Bool
    /// `--no-remote`: do not take over Bluetooth shutter remotes (they are taken over by default).
    public var noRemote: Bool
    /// `--remote NAME` (repeatable): product names to take over instead of the default shutter remote names.
    public var remoteNames: [String]
    /// `--wpm N`: speaking speed of the time estimates, in words per minute.
    public var wordsPerMinute: Double
    /// `--margin P`: margin of error of the time estimates, in percent.
    public var marginPercent: Double

    public init(
        pdfPath: String? = nil,
        windowed: Bool = false,
        timings: Bool = false,
        noReload: Bool = false,
        noRemote: Bool = false,
        remoteNames: [String] = [],
        wordsPerMinute: Double = SpeechEstimator.defaultWordsPerMinute,
        marginPercent: Double = SpeechEstimator.defaultMargin * 100,
        page: Int? = nil,
        qaScript: [QAStep]? = nil,
        qaOut: URL? = nil,
        qaQuitWhenDone: Bool = false,
        showHelp: Bool = false,
        showVersion: Bool = false
    ) {
        self.pdfPath = pdfPath
        self.windowed = windowed
        self.timings = timings
        self.noReload = noReload
        self.noRemote = noRemote
        self.remoteNames = remoteNames
        self.wordsPerMinute = wordsPerMinute
        self.marginPercent = marginPercent
        self.page = page
        self.qaScript = qaScript
        self.qaOut = qaOut
        self.qaQuitWhenDone = qaQuitWhenDone
        self.showHelp = showHelp
        self.showVersion = showVersion
    }

    public static var usage: String {
        """
        Usage: lectern [options] [deck.pdf]

        Options:
          --windowed      Keep both windows windowed (no full-screen audience window)
          --page N        Start at page N (1-based)
          --timings       Record slide timings to a CSV next to the PDF as you go (this run only)
          --no-reload     Do not reload the deck when the PDF or its .pdfpc file changes on disk
          --no-remote     Do not take over Bluetooth shutter remotes (they advance the slides by default)
          --remote NAME   Take over devices whose product name contains NAME instead of "Selfie" and
                          "Shutter" (repeat for several names)
          --wpm N         Speaking speed of the time estimates, in words per minute (default 130)
          --margin P      Margin of error of the time estimates, in percent (default 15)
          --help          Show this help
          --version       Show the version
        """
    }

    public static var versionString: String {
        "Lectern \(LecternVersion.current)"
    }

    /// Parses arguments WITHOUT the program name (pass `CommandLine.arguments.dropFirst()`).
    ///
    /// Ignores `-psn_*` and AppKit `-NS*` / `-Apple*` flags (and their value). Unknown `-`/`--` flags throw.
    /// A second positional argument throws `.unexpectedArgument`. No PDF argument is valid (`pdfPath == nil`).
    ///
    /// `--help` / `-h` anywhere wins over every other error: the result is then `showHelp == true`
    /// (other flags may be unparsed), never a thrown error.
    public static func parse(_ args: [String]) throws(LaunchError) -> LaunchOptions {
        do {
            return try parseStrict(args)
        } catch {
            if args.contains("--help") || args.contains("-h") {
                return LaunchOptions(showHelp: true)
            }
            throw error
        }
    }

    private static func parseStrict(_ args: [String]) throws(LaunchError) -> LaunchOptions {
        var options = LaunchOptions()
        var qaQuitFlag = false
        var index = 0

        func value(for flag: String, inlineValue: String?) throws(LaunchError) -> String {
            if let inlineValue { return inlineValue }
            guard index + 1 < args.count, !args[index + 1].hasPrefix("--") else {
                throw .missingValue(flag)
            }
            index += 1
            return args[index]
        }

        while index < args.count {
            let arg = args[index]
            defer { index += 1 }

            if arg.hasPrefix("-psn_") { continue }
            if arg.hasPrefix("-NS") || arg.hasPrefix("-Apple") {
                if index + 1 < args.count, !args[index + 1].hasPrefix("-") { index += 1 }
                continue
            }

            if arg.hasPrefix("--") {
                var flag = arg
                var inline: String?
                if let eq = arg.firstIndex(of: "=") {
                    flag = String(arg[..<eq])
                    inline = String(arg[arg.index(after: eq)...])
                }
                switch flag {
                case "--windowed":
                    options.windowed = true
                case "--timings":
                    options.timings = true
                case "--no-reload":
                    options.noReload = true
                case "--no-remote":
                    options.noRemote = true
                case "--remote":
                    let raw = try value(for: flag, inlineValue: inline)
                    let name = raw.trimmingCharacters(in: .whitespaces)
                    if name.isEmpty { throw .missingValue(flag) }
                    options.remoteNames.append(name)
                case "--help":
                    options.showHelp = true
                case "--version":
                    options.showVersion = true
                case "--qa-quit":
                    qaQuitFlag = true
                case "--page":
                    let raw = try value(for: flag, inlineValue: inline)
                    guard let n = Int(raw), n >= 1 else { throw .badPage(raw) }
                    options.page = n
                case "--wpm":
                    let raw = try value(for: flag, inlineValue: inline)
                    guard let n = Double(raw), n.isFinite, n > 0 else { throw .badWPM(raw) }
                    options.wordsPerMinute = n
                case "--margin":
                    let raw = try value(for: flag, inlineValue: inline)
                    guard let p = Double(raw), p.isFinite, p >= 0, p < 100 else { throw .badMargin(raw) }
                    options.marginPercent = p
                case "--qa-script":
                    let raw = try value(for: flag, inlineValue: inline)
                    do {
                        options.qaScript = try QAScript.parse(raw)
                    } catch {
                        throw .badQAScript(String(describing: error))
                    }
                case "--qa-out":
                    let raw = try value(for: flag, inlineValue: inline)
                    options.qaOut = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
                default:
                    throw .unknownFlag(arg)
                }
                continue
            }

            if arg == "-h" {
                options.showHelp = true
                continue
            }
            if arg.hasPrefix("-") && arg.count > 1 {
                throw .unknownFlag(arg)
            }
            if options.pdfPath != nil { throw .unexpectedArgument(arg) }
            options.pdfPath = arg
        }

        if options.noRemote, !options.remoteNames.isEmpty { throw .conflictingRemoteFlags }

        let scriptQuits = options.qaScript?.contains(.quit) ?? false
        options.qaQuitWhenDone = qaQuitFlag || scriptQuits
        return options
    }

    /// The estimator configured by `--wpm` and `--margin`.
    public var speechEstimator: SpeechEstimator {
        SpeechEstimator(wordsPerMinute: wordsPerMinute, margin: marginPercent / 100)
    }

    /// `pdfPath` with `~` expanded, resolved against `currentDirectory` when relative.
    public func resolvedPDFURL(currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) -> URL? {
        guard let pdfPath, !pdfPath.isEmpty else { return nil }
        let expanded = (pdfPath as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL
        }
        let base = URL(fileURLWithPath: currentDirectory.path, isDirectory: true)
        return URL(fileURLWithPath: expanded, relativeTo: base).standardizedFileURL
    }
}
