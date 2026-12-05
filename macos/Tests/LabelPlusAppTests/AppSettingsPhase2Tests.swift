import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class AppSettingsPhase2Tests: XCTestCase {
    @MainActor
    func testPhase2SettingsPersistenceRecentFilesProgressAndSecretStore() throws {
        let suiteName = "com.labelplus.phase2.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let secretStore = InMemorySecretStore()

        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "phase2_settings",
            secretStore: secretStore
        )
        store.appLanguage = .zhHant
        store.autoCheckUpdate = false
        store.lastUpdateNoticeTimestamp = 1_700_000_000
        store.autoOpenLastFile = true
        store.autoCheckBackup = false
        store.checkFormatWhenSave = false
        store.selectedTranslationAPI = .fanhuaji
        XCTAssertTrue(store.saveBaiduCredentials(appId: "demo_app_id", secretKey: "demo_secret"))
        XCTAssertTrue(store.hasBaiduCredentials)

        // Verify credentials are NOT stored in UserDefaults JSON payload
        store.flushPendingPersistence()
        let rawPayload = try XCTUnwrap(defaults.data(forKey: "phase2_settings"))
        let rawString = String(decoding: rawPayload, as: UTF8.self)
        XCTAssertFalse(rawString.contains("demo_secret"))
        XCTAssertFalse(rawString.contains("demo_app_id"))

        // Verify recent files ordering, deduplication, and progress persistence
        let fileA = URL(fileURLWithPath: "/tmp/a.txt")
        let fileB = URL(fileURLWithPath: "/tmp/b.json")
        store.recordRecentFile(url: fileA, pageIndex: 0, labelIndex: 0)
        store.updateRecentProgress(url: fileA, pageIndex: 2, labelIndex: 5)
        store.recordRecentFile(url: fileB, pageIndex: 1, labelIndex: 3)
        store.recordRecentFile(url: fileA, pageIndex: 0, labelIndex: 0) // moves A back to front preserving progress!
        store.flushPendingPersistence()

        let reloaded = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "phase2_settings",
            secretStore: secretStore
        )
        XCTAssertEqual(reloaded.appLanguage, .zhHant)
        XCTAssertEqual(reloaded.t("tab.general"), "一般")
        XCTAssertFalse(reloaded.autoCheckUpdate)
        XCTAssertEqual(reloaded.lastUpdateNoticeTimestamp, 1_700_000_000)
        XCTAssertTrue(reloaded.autoOpenLastFile)
        XCTAssertFalse(reloaded.autoCheckBackup)
        XCTAssertFalse(reloaded.checkFormatWhenSave)
        XCTAssertEqual(reloaded.selectedTranslationAPI, .fanhuaji)
        XCTAssertEqual(reloaded.loadBaiduCredentials().appId, "demo_app_id")
        XCTAssertEqual(reloaded.loadBaiduCredentials().secretKey, "demo_secret")
        XCTAssertEqual(reloaded.recentFiles.map(\.path), [fileA.standardizedFileURL.path, fileB.standardizedFileURL.path])
        let progressA = try XCTUnwrap(reloaded.recentProgress(for: fileA))
        XCTAssertEqual(progressA.pageIndex, 2)
        XCTAssertEqual(progressA.labelIndex, 5)

        reloaded.clearBaiduCredentials()
        XCTAssertFalse(reloaded.hasBaiduCredentials)
    }

    @MainActor
    func testFormatCheckerDetectionSingleFixAndBatchFixWithSingleUndo() throws {
        let suiteName = "com.labelplus.checker.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "checker_settings",
            secretStore: InMemorySecretStore()
        )
        store.checkFormatWhenSave = true

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.newDocument()
        vm.addPage(name: "01.jpg")
        vm.addLabel(x: 0.2, y: 0.2, categoryIndex: 0, translation: "什么...怎么会这样")
        vm.addLabel(x: 0.4, y: 0.4, categoryIndex: 0, translation: "第一行\n\n第二行。。")

        let issues = FormatCheckerService.scan(snapshot: vm.snapshot)
        XCTAssertEqual(issues.count, 3)

        // Save is intercepted by format checker and opens sheet
        let saved = vm.saveDocument()
        XCTAssertFalse(saved)
        XCTAssertTrue(vm.isShowingFormatChecker)
        XCTAssertTrue(vm.hasPendingSaveAfterFormatCheck)

        // Batch fix resolves all 3 issues in ONE undoable engine command
        vm.fixAllFormatIssues()
        XCTAssertTrue(vm.formatCheckerIssues.isEmpty)
        XCTAssertEqual(vm.snapshot.pages[0].labels[0].translation, "什么…怎么会这样")
        XCTAssertEqual(vm.snapshot.pages[0].labels[1].translation, "第一行\n第二行…")

        // Single undo reverts both labels back to original text
        vm.undo()
        XCTAssertEqual(vm.snapshot.pages[0].labels[0].translation, "什么...怎么会这样")
        XCTAssertEqual(vm.snapshot.pages[0].labels[1].translation, "第一行\n\n第二行。。")
    }

    @MainActor
    func testLocalScriptConversionBatchUndoAndBackupDetection() async throws {
        let suiteName = "com.labelplus.scriptbak.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "scriptbak_settings",
            secretStore: InMemorySecretStore()
        )
        store.selectedTranslationAPI = .systemLocal
        store.checkFormatWhenSave = false

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.newDocument()
        vm.addPage(name: "01.jpg")
        vm.addLabel(x: 0.2, y: 0.2, categoryIndex: 0, translation: "漫畫翻譯測試")
        vm.addLabel(x: 0.5, y: 0.5, categoryIndex: 0, translation: "語音與圖畫")

        // Traditional -> Simplified offline conversion
        await vm.convertAllTranslations(direction: .toSimplified)
        XCTAssertEqual(vm.snapshot.pages[0].labels[0].translation, "漫画翻译测试")
        XCTAssertEqual(vm.snapshot.pages[0].labels[1].translation, "语音与图画")

        // Single undo restores both labels
        vm.undo()
        XCTAssertEqual(vm.snapshot.pages[0].labels[0].translation, "漫畫翻譯測試")
        XCTAssertEqual(vm.snapshot.pages[0].labels[1].translation, "語音與圖畫")

        // Backup creation and newer-different backup detection
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp_bak_suite_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let docURL = tmpDir.appendingPathComponent("chapter01.txt")
        XCTAssertTrue(vm.saveDocument(to: docURL, format: .lpText))
        XCTAssertFalse(vm.snapshot.isDirty)

        // Backdate original file so backup mtime is strictly newer
        let pastDate = Date().addingTimeInterval(-120)
        try FileManager.default.setAttributes([.modificationDate: pastDate], ofItemAtPath: docURL.path)

        // Edit translation & create backup -> dirty flag stays true, backup detected as newer & different
        vm.selectLabel(0)
        vm.updateSelectedTranslation("修改后的最新译文")
        XCTAssertTrue(vm.snapshot.isDirty)
        let bakURL = try XCTUnwrap(vm.performBackupNow())
        XCTAssertTrue(FileManager.default.fileExists(atPath: bakURL.path))
        XCTAssertTrue(vm.snapshot.isDirty)
        XCTAssertNotNil(vm.hudState.lastBackupDate)

        // Compare against original saved file on disk: BackupManager must detect newer different backup
        let diskSession = try DocumentSession.fromFile(path: docURL.path)
        let detected = BackupManager.findNewerDifferentBackup(for: docURL, currentSnapshot: diskSession.snapshot())
        XCTAssertEqual(detected?.standardizedFileURL.path, bakURL.standardizedFileURL.path)

        // If disk snapshot matches backup text, BackupManager ignores it silently
        let identicalDetected = BackupManager.findNewerDifferentBackup(for: docURL, currentSnapshot: vm.snapshot)
        XCTAssertNil(identicalDetected)
    }

    func testUpdateCheckerSemanticVersionParsingAndSuppressionWindow() throws {
        let v1 = try XCTUnwrap(AppSemanticVersion(parsing: "v0.1.0"))
        let v2 = try XCTUnwrap(AppSemanticVersion(parsing: "0.2.0-beta.1"))
        let v3 = try XCTUnwrap(AppSemanticVersion(parsing: "1.0"))
        XCTAssertTrue(v1 < v2)
        XCTAssertTrue(v2 < v3)

        let payload = """
        {
          "tag_name": "v0.3.1",
          "html_url": "https://github.com/Ya-yadesu/LabelPlusFX_New/releases/tag/v0.3.1",
          "body": "Release notes"
        }
        """
        let parsed = try UpdateCheckerService.parseReleaseResponse(
            data: Data(payload.utf8),
            currentVersion: v1
        )
        XCTAssertTrue(parsed.hasUpdate)
        XCTAssertEqual(parsed.latestVersion.description, "0.3.1")

        let now = Date(timeIntervalSince1970: 2_000_000)
        XCTAssertTrue(UpdateCheckerService.shouldRunAutoCheck(now: now, lastSuppressedTimestamp: 0))
        XCTAssertFalse(
            UpdateCheckerService.shouldRunAutoCheck(
                now: now,
                lastSuppressedTimestamp: now.addingTimeInterval(-3 * 86400).timeIntervalSince1970
            )
        )
        XCTAssertTrue(
            UpdateCheckerService.shouldRunAutoCheck(
                now: now,
                lastSuppressedTimestamp: now.addingTimeInterval(-8 * 86400).timeIntervalSince1970
            )
        )

        // Review #7: Points to labelplus-app repo and handles HTTP 404 gracefully without throwing
        XCTAssertTrue(UpdateCheckerService.defaultReleasesAPIURL.absoluteString.contains("/Ya-yadesu/labelplus-app/"))
        let notFoundResult = try UpdateCheckerService.handleHTTPResponse(
            statusCode: 404,
            data: Data(),
            currentVersion: v1
        )
        XCTAssertFalse(notFoundResult.hasUpdate)
        XCTAssertEqual(notFoundResult.latestVersion, v1)
    }

    @MainActor
    func testPhase2ReviewFixesRecoveryDirtyPerFileBackupToggleProgressBaiduLinesAndTrilingualMenu() async throws {
        let suiteName = "com.labelplus.p2review.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "p2review_settings",
            secretStore: InMemorySecretStore()
        )
        store.checkFormatWhenSave = false

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp_p2review_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fileA = tmpDir.appendingPathComponent("第01话.txt")
        let fileB = tmpDir.appendingPathComponent("第02话.txt")

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.newDocument()
        vm.addPage(name: "001.jpg")
        vm.addLabel(x: 0.2, y: 0.2, categoryIndex: 0, translation: "第1话原稿")
        vm.addPage(name: "002.jpg")
        vm.addLabel(x: 0.3, y: 0.3, categoryIndex: 0, translation: "第1话第2页A")
        vm.addLabel(x: 0.4, y: 0.4, categoryIndex: 0, translation: "第1话第2页B")
        XCTAssertTrue(vm.saveDocument(to: fileA, format: .lpText))

        // Review #5: Browsing pages/labels immediately persists reading progress without requiring a save
        vm.selectPage(1)
        vm.selectLabel(1)
        let savedProg = try XCTUnwrap(store.recentProgress(for: fileA))
        XCTAssertEqual(savedProg.pageIndex, 1)
        XCTAssertEqual(savedProg.labelIndex, 1)

        // Backdate fileA so any backup created later has strictly newer mtime
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-120)],
            ofItemAtPath: fileA.path
        )

        // Save fileB in the SAME folder, edit it, and check Review #4 (autoCheckBackup == false blocks backup)
        vm.newDocument()
        vm.addPage(name: "010.jpg")
        vm.addLabel(x: 0.5, y: 0.5, categoryIndex: 0, translation: "第2话原稿")
        XCTAssertTrue(vm.saveDocument(to: fileB, format: .lpText))
        vm.selectLabel(0)
        vm.updateSelectedTranslation("第2话修改版")

        store.autoCheckBackup = false
        XCTAssertNil(vm.performBackupNow())
        XCTAssertFalse(FileManager.default.fileExists(atPath: BackupManager.backupDirectory(for: fileB).path))

        // Re-enable autoCheckBackup and create backup for fileB
        store.autoCheckBackup = true
        let bakB = try XCTUnwrap(vm.performBackupNow())
        XCTAssertTrue(FileManager.default.fileExists(atPath: bakB.path))
        XCTAssertEqual(BackupManager.inferredProjectDirectory(forBackupURL: bakB).standardizedFileURL.path, tmpDir.standardizedFileURL.path)

        // Review #2: Opening older fileA in the SAME folder must NOT pick up fileB's backup!
        let diskSessionA = try DocumentSession.fromFile(path: fileA.path)
        XCTAssertNil(BackupManager.findNewerDifferentBackup(for: fileA, currentSnapshot: diskSessionA.snapshot()))

        // Review #1: Recovering from backup marks session dirty and preserves target format (.lpText)
        vm.loadBackupFile(at: bakB, targetFormat: .lpText)
        XCTAssertTrue(vm.snapshot.isDirty)
        XCTAssertEqual(vm.snapshot.sourceFormat, .lpText)

        // Review #3: Baidu line-slot conversion preserves internal blank lines & empty labels with zero delimiter
        let baiduInput = [
            "第一行\n\n第三行",
            "",
            "單行文本\n第二句",
        ]
        var sentBatches: [[String]] = []
        let baiduOutput = try await ScriptConversionService.convertViaBaiduLineSlots(
            texts: baiduInput,
            maxChunkChars: 10
        ) { lines in
            sentBatches.append(lines)
            return lines.map { "[\($0)]" }
        }
        XCTAssertGreaterThanOrEqual(sentBatches.count, 2)
        XCTAssertEqual(baiduOutput, [
            "[第一行]\n\n[第三行]",
            "",
            "[單行文本]\n[第二句]",
        ])

        // Review #6: Bidirectional tri-lingual menu localization switches cleanly across all 3 languages
        let fileItem = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        let subMenu = NSMenu(title: "File")
        let settingsItem = NSMenuItem(title: "Settings…", action: nil, keyEquivalent: ",")
        subMenu.addItem(settingsItem)
        fileItem.submenu = subMenu

        AppMenuLocalizer.localizeMenuItem(fileItem, language: .zhHans)
        XCTAssertEqual(fileItem.title, "文件")
        XCTAssertEqual(settingsItem.title, "设置…")

        AppMenuLocalizer.localizeMenuItem(fileItem, language: .zhHant)
        XCTAssertEqual(fileItem.title, "檔案")
        XCTAssertEqual(settingsItem.title, "設定…")

        AppMenuLocalizer.localizeMenuItem(fileItem, language: .english)
        XCTAssertEqual(fileItem.title, "File")
        XCTAssertEqual(settingsItem.title, "Settings…")

        // Secondary system menus & localized WorkMode / ViewMode / Undo command descriptions
        let writingTools = NSMenuItem(title: "Writing Tools", action: nil, keyEquivalent: "")
        AppMenuLocalizer.localizeMenuItem(writingTools, language: .zhHans)
        XCTAssertEqual(writingTools.title, "写作工具")
        AppMenuLocalizer.localizeMenuItem(writingTools, language: .zhHant)
        XCTAssertEqual(writingTools.title, "書寫工具")
        AppMenuLocalizer.localizeMenuItem(writingTools, language: .english)
        XCTAssertEqual(writingTools.title, "Writing Tools")

        XCTAssertEqual(WorkMode.label.localizedName(for: .english), "Label Mode")
        XCTAssertEqual(WorkMode.input.localizedName(for: .zhHant), "輸入模式")
        XCTAssertEqual(ViewMode.group.localizedName(for: .english), "Group View")
        XCTAssertEqual(L10n.localizeCommandDescription("Add Label", language: .english), "Add Label")
        XCTAssertEqual(L10n.localizeCommandDescription("Add Label", language: .zhHant), "新增標號")
        XCTAssertEqual(L10n.localizeCommandDescription("Add Page '01.jpg'", language: .zhHans), "新增页面 '01.jpg'")
        XCTAssertEqual(L10n.formatParen("Undo", detail: "Add Label", language: .english), "Undo (Add Label)")
        XCTAssertEqual(L10n.formatParen("撤销", detail: "添加标号", language: .zhHans), "撤销（添加标号）")
    }
}
