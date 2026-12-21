import Foundation
import LabelPlusEngine
import XCTest

private final class EventRecorder: SessionEventListener, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [DocumentEvent] = []

    var events: [DocumentEvent] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func onEvent(event: DocumentEvent) {
        lock.lock()
        storage.append(event)
        lock.unlock()
    }
}

final class EngineIntegrationTests: XCTestCase {
    func testDynamicEngineEndToEndRoundtripAndUndoRedo() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // LabelPlusAppTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // macos
            .deletingLastPathComponent() // repo root
        let expectedVersion = try String(
            contentsOf: repoRoot.appendingPathComponent("VERSION"),
            encoding: .utf8
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(engineVersion(), expectedVersion)

        let sampleLP = """
        1,0
        -
        框内
        框外
        -
        测试项目


        >>>>>>>>[001.jpg]<<<<<<<<
        ----------------[1]----------------[0.2500,0.5000,1]
        初始翻译

        """

        let session = try DocumentSession.fromLpText(text: sampleLP)
        let recorder = EventRecorder()
        let token = session.addListener(listener: recorder)
        defer { session.removeListener(token: token) }

        XCTAssertEqual(session.snapshot().categories.map(\.colorHex), ["FF0000", "0000FF"])
        XCTAssertFalse(session.isDirty())

        // Edit label translation
        try session.setLabelTranslation(
            pageIndex: 0,
            labelIndex: 0,
            translation: "修改后的翻译",
            coalesce: false
        )
        XCTAssertTrue(session.isDirty())
        XCTAssertEqual(session.snapshot().pages[0].labels[0].effectiveText, "修改后的翻译")

        // Undo returns to clean saved state
        try session.undo()
        XCTAssertFalse(session.isDirty())
        XCTAssertEqual(session.snapshot().pages[0].labels[0].effectiveText, "初始翻译")

        // Redo reapplies edit
        try session.redo()
        XCTAssertEqual(session.snapshot().pages[0].labels[0].effectiveText, "修改后的翻译")

        // Save to temporary LP file and reload
        let tmpDir = FileManager.default.temporaryDirectory
        let tmpLP = tmpDir.appendingPathComponent("lp_roundtrip_\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: tmpLP) }

        try session.saveToFile(path: tmpLP.path, format: .lpText)
        XCTAssertFalse(session.isDirty())

        let reloaded = try DocumentSession.fromFile(path: tmpLP.path)
        XCTAssertEqual(reloaded.snapshot().pages[0].labels[0].translation, "修改后的翻译")
        XCTAssertGreaterThanOrEqual(recorder.events.count, 4)
    }

    func testMeoJsonPreservesCategoryColors() throws {
        let meo = """
        {
          "version": [1, 0],
          "comment": "Meo 注释",
          "groupList": [
            { "name": "框内", "color": "AA1122" },
            { "name": "旁白", "color": "33CC99" }
          ],
          "transMap": {
            "001.png": [
              { "index": 1, "groupId": 1, "x": 0.4, "y": 0.6, "text": "旁白内容" }
            ]
          }
        }
        """

        let session = try DocumentSession.fromMeoJson(json: meo)
        let snap = session.snapshot()
        XCTAssertEqual(snap.categories[0].colorHex, "AA1122")
        XCTAssertEqual(snap.categories[1].colorHex, "33CC99")
        XCTAssertEqual(snap.pages[0].labels[0].effectiveText, "旁白内容")
    }

    func testMeoJsonPreservesPageOrderAndCoalesceNoop() throws {
        let session = DocumentSession()
        try session.updateCategory(index: 0, name: "框内", colorHex: "#123456")
        let cat2 = try session.addCategory(name: "旁白", colorHex: "#778899EE")
        XCTAssertEqual(cat2, 2)

        _ = try session.addPage(name: "2.jpg")
        _ = try session.addPage(name: "10.jpg")
        _ = try session.addPage(name: "1.jpg")
        try session.movePage(fromIndex: 2, toIndex: 0)

        // Meo JSON preserves page order including movePage
        let meoJson = try session.exportMeoJson()
        let reloadedMeo = try DocumentSession.fromMeoJson(json: meoJson)
        XCTAssertEqual(reloadedMeo.snapshot().pages.map(\.name), ["1.jpg", "2.jpg", "10.jpg"])

        // Coalescing back to original translation pops no-op and clears dirty
        let labelIdx = try reloadedMeo.addLabel(
            pageIndex: 0,
            x: 0.5,
            y: 0.5,
            categoryIndex: 0,
            translation: "初始"
        )
        reloadedMeo.markSaved()
        XCTAssertFalse(reloadedMeo.isDirty())

        try reloadedMeo.setLabelTranslation(
            pageIndex: 0,
            labelIndex: labelIdx,
            translation: "初始A",
            coalesce: false
        )
        XCTAssertTrue(reloadedMeo.isDirty())

        try reloadedMeo.setLabelTranslation(
            pageIndex: 0,
            labelIndex: labelIdx,
            translation: "初始",
            coalesce: true
        )
        XCTAssertFalse(reloadedMeo.isDirty())

        // Invalid category names and out-of-bounds groupId rejected
        XCTAssertThrowsError(try reloadedMeo.addCategory(name: "bad name", colorHex: nil))
        XCTAssertThrowsError(try reloadedMeo.addCategory(name: "bad|name", colorHex: nil))
        let invalidMeo = """
        {
          "version": [1, 0],
          "groupList": [{ "name": "框内", "color": "FF0000" }],
          "transMap": {
            "01.jpg": [{ "index": 1, "groupId": 9, "x": 0.5, "y": 0.5, "text": "x" }]
          }
        }
        """
        XCTAssertThrowsError(try DocumentSession.fromMeoJson(json: invalidMeo))
    }
}
