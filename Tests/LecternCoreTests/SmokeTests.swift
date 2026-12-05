import Testing
@testable import LecternCore

@Suite struct SmokeTests {
    @Test func versionIsNotEmpty() {
        #expect(!LecternVersion.current.isEmpty)
    }
}
