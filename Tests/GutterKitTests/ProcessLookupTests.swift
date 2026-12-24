import Darwin
@testable import GutterKit
import Testing

@Suite("Finding an app's process")
struct ProcessLookupTests {
    private let ownPath = ProcessLookup.path(of: getpid())

    @Test("A valid reported ID is used as is")
    func reported() {
        #expect(ProcessLookup.processID(reported: 42, executablePath: nil) { _ in false } == 42)
    }

    @Test("A missing ID is found from the executable")
    func missing() throws {
        let path = try #require(ownPath)
        #expect(ProcessLookup.processID(reported: -1, executablePath: path) { $0 == getpid() } == getpid())
    }

    @Test("Another process running the same executable is not mistaken for the app")
    func differentApp() throws {
        let path = try #require(ownPath)
        #expect(ProcessLookup.processID(reported: -1, executablePath: path) { _ in false } == nil)
    }

    @Test("Nothing is found for an unknown executable", arguments: [nil, "/nowhere/App"])
    func unknown(path: String?) {
        #expect(ProcessLookup.processID(reported: -1, executablePath: path) { _ in true } == nil)
    }
}
