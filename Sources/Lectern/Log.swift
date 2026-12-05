import Foundation
import os

enum Log {
    static let app = Logger(subsystem: "local.rubens.lectern", category: "app")
    static let render = Logger(subsystem: "local.rubens.lectern", category: "render")
    static let ui = Logger(subsystem: "local.rubens.lectern", category: "ui")
}

/// Writes a `LECTERN-QA:`-prefixed line to stdout (read by external QA drivers).
func qaPrint(_ message: String) {
    FileHandle.standardOutput.write(Data(("LECTERN-QA: " + message + "\n").utf8))
}

func printStderr(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}
