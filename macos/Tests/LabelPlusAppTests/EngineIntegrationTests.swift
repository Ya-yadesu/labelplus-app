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
        XCTAssertEqual(engineVersion(), "0.1.0")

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

    func testMeoJsonPreservesCategoryColorsAndRejectsInvalidSdkJson() throws {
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

        XCTAssertThrowsError(try DocumentSession.fromSdkJson(json: meo))

        let session = try DocumentSession.fromMeoJson(json: meo)
        let snap = session.snapshot()
        XCTAssertEqual(snap.categories[0].colorHex, "AA1122")
        XCTAssertEqual(snap.categories[1].colorHex, "33CC99")
        XCTAssertEqual(snap.pages[0].labels[0].effectiveText, "旁白内容")
    }
}
