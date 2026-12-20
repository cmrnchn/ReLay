import XCTest
@testable import ReLayCore

final class LoggerTests: XCTestCase {
    func testFailedWriteDiscardsHandleAndNextBatchAppends() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var handle: FileHandle?
        defer {
            try? handle?.close()
            try? FileManager.default.removeItem(at: url)
        }

        Logger.append(Data("first".utf8), to: url, using: &handle)
        try XCTUnwrap(handle).close()
        Logger.append(Data("failed".utf8), to: url, using: &handle)
        XCTAssertNil(handle)

        Logger.append(Data("next".utf8), to: url, using: &handle)
        XCTAssertEqual(try Data(contentsOf: url), Data("firstnext".utf8))
    }
}
