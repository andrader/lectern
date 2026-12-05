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
        case "nextlogical" where argument == nil:
            return .nextLogical
        case "prevlogical" where argument == nil, "previouslogical" where argument == nil:
            return .prevLogical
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
