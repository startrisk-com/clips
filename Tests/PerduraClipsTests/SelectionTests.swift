import XCTest
@testable import PerduraClips

final class SelectionTests: XCTestCase {
    private let list = ["a", "b", "c", "d", "e"]

    private func click(_ name: String, shift: Bool = false, command: Bool = false,
                       _ sel: inout Set<String>, _ anchor: inout String?) -> Selection.Action {
        Selection.click(name, shift: shift, command: command, in: list, selection: &sel, anchor: &anchor)
    }

    func testPlainClickOpensWhenNothingIsSelected() {
        var sel: Set<String> = []
        var anchor: String?
        XCTAssertEqual(click("b", &sel, &anchor), .open)
        XCTAssertTrue(sel.isEmpty)
    }

    func testShiftClickSelectsARangeFromTheAnchor() {
        var sel: Set<String> = []
        var anchor: String?
        XCTAssertEqual(click("b", shift: true, &sel, &anchor), .changed)
        XCTAssertEqual(sel, ["b"])
        XCTAssertEqual(click("d", shift: true, &sel, &anchor), .changed)
        XCTAssertEqual(sel, ["b", "c", "d"])
        // Shifting back past the anchor replaces the range rather than adding to it.
        XCTAssertEqual(click("a", shift: true, &sel, &anchor), .changed)
        XCTAssertEqual(sel, ["a", "b"])
    }

    func testCommandClickToggles() {
        var sel: Set<String> = []
        var anchor: String?
        _ = click("a", command: true, &sel, &anchor)
        _ = click("c", command: true, &sel, &anchor)
        XCTAssertEqual(sel, ["a", "c"])
        _ = click("a", command: true, &sel, &anchor)
        XCTAssertEqual(sel, ["c"])
        XCTAssertEqual(anchor, "a")
    }

    func testPlainClickClearsASelectionWithoutOpening() {
        var sel: Set<String> = ["a", "b"]
        var anchor: String? = "a"
        XCTAssertEqual(click("e", &sel, &anchor), .changed)
        XCTAssertTrue(sel.isEmpty)
        XCTAssertNil(anchor)
    }
}
