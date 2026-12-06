import Foundation

/// Which window a `focus:` QA step makes key.
public enum QAFocusTarget: String, Equatable, Sendable {
    case audience
    case presenter
}

/// One step of the hidden QA script (`--qa-script`).
public enum QAStep: Equatable, Sendable {
    /// A key name (see `KeyInput.fromQAKeyName`), injected through the real `KeyMapper` path.
    case key(String)
    /// 1-based go-to.
    case page(Int)
    /// Pause in milliseconds.
    case wait(Int)
    case shot(String?)
    case state(String?)
    case focus(QAFocusTarget)
    /// Synthesised click on the current page's video link rect.
    case clickVideo
    case nextLogical
    case prevLogical
    /// Resize a window's content area (`resize:presenter:900x560`).
    case resize(QAFocusTarget, width: Int, height: Int)
    /// Answer the pending quit-confirm sheet: `true` presses Quit (`alert:confirm`), `false` Cancel (`alert:cancel`).
    case alert(confirm: Bool)
    /// Runs the File > Open code path; the QA watcher records the panel's visibility and cancels it.
    case openPanel
    /// Timer > Reset (it has no key): `resettimer`.
    case resetTimer
    /// Opens the PDF at this absolute path through the same replace path as File > Open (`open:/abs/deck.pdf`).
    case open(String)
    case quit
}

public enum QAScriptError: Error, Equatable, Sendable {
    case unknownStep(String)
    case missingArgument(String)
    case badArgument(step: String, value: String)
}

public enum QAScript {
    /// Bare words that map to `.key(word)`.
    static let bareKeyWords: Set<String> = ["next", "prev", "first", "last"]

    /// Parses a comma-separated script such as `"next,next,b,v,shot:s1"`.
    ///
    /// Empty tokens are skipped. Any token that is a valid key name on its own (a single
    /// character or a name such as `enter`, `shift+right`) is a `.key` step, so `b` equals `key:b`.
    public static func parse(_ script: String) throws(QAScriptError) -> [QAStep] {
        var steps: [QAStep] = []
        for rawToken in script.split(separator: ",", omittingEmptySubsequences: true) {
            let token = rawToken.trimmingCharacters(in: .whitespaces)
            if token.isEmpty { continue }
            steps.append(try parseToken(token))
        }
        return steps
    }

    private static func parseToken(_ token: String) throws(QAScriptError) -> QAStep {
        let name: String
        let argument: String?
        if let colon = token.firstIndex(of: ":") {
            name = String(token[..<colon])
            argument = String(token[token.index(after: colon)...])
        } else {
            name = token
            argument = nil
        }
        let lower = name.lowercased()

        switch lower {
        case "key":
            guard let argument, !argument.isEmpty else { throw .missingArgument("key") }
            guard KeyInput.fromQAKeyName(argument) != nil else {
                throw .badArgument(step: "key", value: argument)
            }
            return .key(argument)
        case "page":
            guard let argument, !argument.isEmpty else { throw .missingArgument("page") }
            guard let n = Int(argument), n >= 1 else {
                throw .badArgument(step: "page", value: argument)
            }
            return .page(n)
        case "wait":
            guard let argument, !argument.isEmpty else { throw .missingArgument("wait") }
            guard let n = Int(argument), n >= 0 else {
                throw .badArgument(step: "wait", value: argument)
            }
            return .wait(n)
        case "shot", "state":
            var label: String?
            if let argument, !argument.isEmpty {
                guard !argument.contains("/"), !argument.contains("\\"), argument != ".", argument != ".." else {
                    throw .badArgument(step: lower, value: argument)
                }
                label = argument
            }
            return lower == "shot" ? .shot(label) : .state(label)
        case "focus":
            guard let argument, !argument.isEmpty else { throw .missingArgument("focus") }
            guard let target = QAFocusTarget(rawValue: argument.lowercased()) else {
                throw .badArgument(step: "focus", value: argument)
            }
            return .focus(target)
        case "click":
            guard let argument, !argument.isEmpty else { throw .missingArgument("click") }
            guard argument.lowercased() == "video" else {
                throw .badArgument(step: "click", value: argument)
            }
            return .clickVideo
        case "alert":
            guard let argument, !argument.isEmpty else { throw .missingArgument("alert") }
            switch argument.lowercased() {
            case "confirm": return .alert(confirm: true)
            case "cancel": return .alert(confirm: false)
            default: throw .badArgument(step: "alert", value: argument)
            }
        case "resize":
            guard let argument, !argument.isEmpty else { throw .missingArgument("resize") }
            let parts = argument.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, let target = QAFocusTarget(rawValue: parts[0].lowercased()) else {
                throw .badArgument(step: "resize", value: argument)
            }
            let size = parts[1].lowercased().split(separator: "x", omittingEmptySubsequences: false)
            guard size.count == 2, let w = Int(size[0]), let h = Int(size[1]), w >= 1, h >= 1 else {
                throw .badArgument(step: "resize", value: argument)
            }
            return .resize(target, width: w, height: h)
        case "open":
            guard let argument, !argument.isEmpty else { throw .missingArgument("open") }
            guard argument.hasPrefix("/") else { throw .badArgument(step: "open", value: argument) }
            return .open(argument)
        case "nextlogical" where argument == nil:
            return .nextLogical
        case "prevlogical" where argument == nil, "previouslogical" where argument == nil:
            return .prevLogical
        case "openpanel" where argument == nil:
            return .openPanel
        case "resettimer" where argument == nil:
            return .resetTimer
        case "quit" where argument == nil:
            return .quit
        default:
            break
        }

        if argument == nil {
            if bareKeyWords.contains(lower) { return .key(lower) }
            if KeyInput.fromQAKeyName(token) != nil { return .key(token) }
        }
        throw .unknownStep(token)
    }
}
