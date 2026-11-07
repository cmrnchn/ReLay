import XCTest
@testable import ReLayCore

final class ConnectedLayoutTests: XCTestCase {
    let bounds = CGRect(x: 10, y: 20, width: 1000, height: 600)

    func testFixedSettingsBesideFlexibleBrowser() throws {
        let layout = ConnectedLayout()
        let frames = try XCTUnwrap(layout.frames(
            in: CGRect(x: 0, y: 0, width: 1770, height: 1117),
            minimums: [0: CGSize(width: 668, height: 600), 1: CGSize(width: 800, height: 400)],
            maximums: [0: CGSize(width: 668, height: 600)], gap: 8))
        XCTAssertEqual(frames[0], CGRect(x: 0, y: 0, width: 668, height: 600))
        XCTAssertEqual(frames[1], CGRect(x: 676, y: 0, width: 1094, height: 1117))
        XCTAssertFalse(try XCTUnwrap(frames[0]).intersects(try XCTUnwrap(frames[1])))
        XCTAssertNil(layout.frames(in: CGRect(x: 0, y: 0, width: 1400, height: 1117), minimums: [0: CGSize(width: 668,height: 600), 1: CGSize(width: 800,height: 400)], gap: 8))
    }

    func testLiteralHalvesAndSharedResize() throws {
        var layout = ConnectedLayout()
        XCTAssertEqual(layout.blockIDs, [0, 1])
        XCTAssertEqual(try XCTUnwrap(layout.frames(in: bounds))[0], CGRect(x: 10, y: 20, width: 500, height: 600))
        XCTAssertTrue(layout.resize(blockID: 0, edge: .right, to: CGPoint(x: 710, y: 0), in: bounds))
        let frames = try XCTUnwrap(layout.frames(in: bounds))
        XCTAssertEqual(frames[0], CGRect(x: 10, y: 20, width: 700, height: 600))
        XCTAssertEqual(frames[1], CGRect(x: 710, y: 20, width: 300, height: 600))
        XCTAssertFalse(layout.resize(blockID: 0, edge: .left, to: .zero, in: bounds))
    }

    func testCascadeConstraintsAndGap() throws {
        var layout = try XCTUnwrap(ConnectedLayout.from(rectangles: [0: CGRect(x: 0,y: 0,width: 0.5,height: 1), 1: CGRect(x: 0.5,y: 0,width: 0.5,height: 0.5), 2: CGRect(x: 0.5,y: 0.5,width: 0.5,height: 0.5)]))
        let mins = [2: CGSize(width: 300, height: 100)]
        let maxs = [0: CGSize(width: 650, height: 1000)]
        XCTAssertTrue(layout.resize(blockID: 1, edge: .left, to: CGPoint(x: 990,y: 0), in: bounds, minimums: mins, maximums: maxs, gap: 10))
        let frames = try XCTUnwrap(layout.frames(in: bounds, minimums: mins, maximums: maxs, gap: 10))
        XCTAssertEqual(try XCTUnwrap(frames[0]).width, 650, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(frames[1]).minX, 670, accuracy: 0.001)
        XCTAssertEqual(frames[1]?.width, frames[2]?.width)
        XCTAssertNil(layout.frames(in: bounds, minimums: [0: CGSize(width: 1100,height: 1)]))
    }

    func testSplitCapRemoveFillAndStableIDs() throws {
        var layout = ConnectedLayout(count: 1)
        XCTAssertTrue(layout.split(blockID: 0))
        XCTAssertTrue(layout.remove(blockID: 0))
        XCTAssertEqual(layout.blockIDs, [1])
        XCTAssertEqual(layout.frames(in: bounds)?[1], bounds)
        while layout.blockIDs.count < 6 { XCTAssertTrue(layout.split(blockID: layout.blockIDs[0])) }
        XCTAssertFalse(layout.split(blockID: layout.blockIDs[0]))
        XCTAssertFalse(layout.remove(blockID: 999))
        for count in 1...6 {
            let frames = try XCTUnwrap(ConnectedLayout(count: count).frames(in: bounds))
            XCTAssertEqual(frames.count, count)
            XCTAssertEqual(frames.values.reduce(CGFloat(0)) { $0 + $1.width * $1.height }, 600000, accuracy: 0.001)
        }
    }

    func testSwapSerializationAndInvalidTree() throws {
        var layout = ConnectedLayout()
        layout.swap(0, 1)
        XCTAssertEqual(layout.frames(in: bounds)?[1]?.minX, 10)
        XCTAssertEqual(try JSONDecoder().decode(ConnectedLayout.self, from: JSONEncoder().encode(layout)), layout)
        let encoded = try JSONEncoder().encode(ConnectedLayout())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["root"] = ["axis": "x", "ratio": 0.5, "first": ["id": 0], "second": ["id": 0]]
        XCTAssertThrowsError(try JSONDecoder().decode(ConnectedLayout.self, from: JSONSerialization.data(withJSONObject: object)))
    }

    func testDecoderRejectsInvalidRatiosCountsAndAllocator() throws {
        let first: [String: Any] = ["id": 0]
        let second: [String: Any] = ["id": 1]
        func data(_ root: [String: Any], next: Int = 10) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["root": root, "nextID": next])
        }
        for ratio in [0.0, 1.0, -0.5, 2.0] {
            XCTAssertThrowsError(try JSONDecoder().decode(ConnectedLayout.self, from: data(["axis": "x", "ratio": ratio, "first": first, "second": second])))
        }
        XCTAssertThrowsError(try JSONDecoder().decode(ConnectedLayout.self, from: data(first, next: 0)))
        var seven: [String: Any] = ["id": 6]
        for id in (0..<6).reversed() { seven = ["axis": "x", "ratio": 0.5, "first": ["id": id], "second": seven] }
        XCTAssertThrowsError(try JSONDecoder().decode(ConnectedLayout.self, from: data(seven)))
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        for ratio in ["NaN", "Infinity", "-Infinity"] {
            XCTAssertThrowsError(try decoder.decode(ConnectedLayout.self, from: data(["axis": "x", "ratio": ratio, "first": first, "second": second])))
        }
    }

    func testTopEdgeResizesBothRowsAndKeepsNestedMinimums() throws {
        var layout = try XCTUnwrap(ConnectedLayout.from(rectangles: [
            4: CGRect(x: 0,y: 0,width: 1,height: 0.5),
            7: CGRect(x: 0,y: 0.5,width: 0.5,height: 0.5),
            9: CGRect(x: 0.5,y: 0.5,width: 0.5,height: 0.5)]))
        let mins = [9: CGSize(width: 200,height: 180)]
        XCTAssertTrue(layout.resize(blockID: 7, edge: .top, to: CGPoint(x: 0,y: 600), in: bounds, minimums: mins, gap: 10))
        let frames = try XCTUnwrap(layout.frames(in: bounds, minimums: mins, gap: 10))
        XCTAssertEqual(frames[4], CGRect(x: 10,y: 20,width: 1000,height: 410))
        XCTAssertEqual(frames[7], CGRect(x: 10,y: 440,width: 495,height: 180))
        XCTAssertEqual(frames[9], CGRect(x: 515,y: 440,width: 495,height: 180))
        let before = layout
        XCTAssertFalse(layout.resize(blockID: 7, edge: .left, to: .zero, in: bounds))
        XCTAssertEqual(layout, before)
    }

    func testPresetRejectsHolesOverlapsAndBadInputs() {
        XCTAssertNil(ConnectedLayout.from(rectangles: [:]))
        XCTAssertNil(ConnectedLayout.from(rectangles: [0: CGRect(x: 0,y: 0,width: 1,height: 1), 1: CGRect(x: 0,y: 0,width: 1,height: 1)]))
        XCTAssertNil(ConnectedLayout.from(rectangles: [0: CGRect(x: 0,y: 0,width: 0.4,height: 1), 1: CGRect(x: 0.6,y: 0,width: 0.4,height: 1)]))
        XCTAssertNil(ConnectedLayout().frames(in: bounds, gap: -.infinity))
        XCTAssertEqual(ConnectedLayout().frames(in: bounds, maximums: [0: CGSize(width: 100,height: 100)])?[0], CGRect(x: 10,y: 20,width: 100,height: 100))
    }
}
