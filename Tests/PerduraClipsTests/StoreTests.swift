import XCTest
@testable import PerduraClips

final class StoreTests: XCTestCase {
    private func tempDir() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("clips-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func testNamesRoundTripWithSenderAndTime() {
        let d = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12, minute: 5, second: 33))!
        let n = Store.clipName(sender: "Sam", label: "Screenshot", ext: ".png", date: d)
        XCTAssertEqual(n, "2026-11-30 120533 [Sam] Screenshot.png")
        let p = Store.parseName(n)
        XCTAssertEqual(p?.sender, "Sam")
        XCTAssertEqual(p?.date, d)
        XCTAssertEqual(p?.rest, "Screenshot.png")
    }

    func testLabelsDropCharactersSharePointRejects() {
        XCTAssertEqual(Store.safe("a:b*c?\"d<e>|f#g%h/i\\j"), "a b c d e f g h i j")
        XCTAssertEqual(Store.safe("   "), "clip")
        XCTAssertEqual(Store.safe("trailing dots..."), "trailing dots")
    }

    func testPastedURLBecomesWeblocAndReadsBack() throws {
        let dir = try tempDir()
        let url = "https://example.com/deals/listing?x=1&y=2"
        let saved = try Store.saveText(dir, sender: "Sam", text: "  \(url)\n")
        XCTAssertTrue(saved.lastPathComponent.hasSuffix("[Sam] Link - example.com listing.webloc"), saved.lastPathComponent)
        XCTAssertEqual(Store.readLink(saved), url)
        let items = Store.list(dir)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].kind, .link)
        XCTAssertEqual(items[0].linkURL?.absoluteString, url)
    }

    func testOtherTextBecomesANote() throws {
        let dir = try tempDir()
        try Store.saveText(dir, sender: "Alex", text: "Have a look at https://x.com\nsecond line")
        let items = Store.list(dir)
        XCTAssertEqual(items.first?.kind, .text)
        XCTAssertEqual(items.first?.preview, "Have a look at https://x.com\nsecond line")
    }

    func testFilesAreCopiedNeverOverwritten() throws {
        let dir = try tempDir(), src = try tempDir()
        let pdf = src.appendingPathComponent("report.pdf")
        try Data("pdf".utf8).write(to: pdf)
        let a = try Store.saveFile(dir, sender: "Sam", source: pdf)
        let b = try Store.saveFile(dir, sender: "Sam", source: pdf)
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(b.lastPathComponent.hasSuffix(" (2).pdf"))
    }

    func testListIsNewestFirstAndSkipsJunk() throws {
        let dir = try tempDir()
        let old = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let new = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        try Data().write(to: dir.appendingPathComponent(Store.clipName(sender: "Sam", label: "old", ext: ".png", date: old)))
        try Data().write(to: dir.appendingPathComponent(Store.clipName(sender: "Alex", label: "new", ext: ".png", date: new)))
        try Data().write(to: dir.appendingPathComponent(".DS_Store"))
        try Data().write(to: dir.appendingPathComponent("~$draft.docx"))
        let items = Store.list(dir)
        XCTAssertEqual(items.map(\.title), ["new.png", "old.png"])
        XCTAssertEqual(items.last?.kind, .image)
    }

    func testDroppedFileIsStagedUnderItsSuggestedName() throws {
        let src = try tempDir().appendingPathComponent("tmp123.png")
        try Data("png".utf8).write(to: src)
        let staged = try XCTUnwrap(Store.stageCopy(of: src, name: "Screenshot 2026-11-30 at 1.12.15 pm.png"))
        XCTAssertEqual(staged.lastPathComponent, "Screenshot 2026-11-30 at 1.12.15 pm.png")
        XCTAssertEqual(try Data(contentsOf: staged), Data("png".utf8))
    }

    func testOnlyStagedDropsAreDiscarded() throws {
        let own = try tempDir().appendingPathComponent("mine.txt")
        try Data("x".utf8).write(to: own)
        Store.discardStaged(own)
        XCTAssertTrue(FileManager.default.fileExists(atPath: own.path))

        let staged = try XCTUnwrap(Store.stageCopy(of: own))
        Store.discardStaged(staged)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.deletingLastPathComponent().path))
    }

    func testMissingFolderListsEmpty() {
        XCTAssertTrue(Store.list(URL(fileURLWithPath: "/nope/not/here")).isEmpty)
    }

    func testVersionCompare() {
        XCTAssertTrue(Updater.isNewer("1.0.10", than: "1.0.9"))
        XCTAssertTrue(Updater.isNewer("1.1", than: "1.0.9"))
        XCTAssertFalse(Updater.isNewer("1.0.0", than: "1.0"))
    }
}
