import AppKit
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import SwiftUI
import XCTest

final class ProjectPicturesAndSearchTests: XCTestCase {
    @MainActor
    private func makeIsolatedStore() throws -> (AppSettingsStore, String) {
        let suiteName = "com.labelplus.pics_search.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        return (store, suiteName)
    }

    private func cleanupDefaults(_ suiteName: String) {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    func testNaturalSortAndFolderScanning() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-scan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let filenames = [
            "10.jpg",
            "2.jpg",
            "1.jpg",
            "ch1_p10.png",
            "ch1_p2.png",
            "cover.WEBP",
            "notes.txt",
            ".hidden.png",
            "readme.md",
        ]
        for name in filenames {
            try Data("dummy".utf8).write(to: tempDir.appendingPathComponent(name))
        }
        // Subdirectory with image-like name should be ignored
        let subDir = tempDir.appendingPathComponent("nested.jpg", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let scanned = ProjectImageScanner.scanImageFilenames(in: tempDir)
        XCTAssertEqual(scanned, ["1.jpg", "2.jpg", "10.jpg", "ch1_p2.png", "ch1_p10.png", "cover.WEBP"])
    }

    func testClassifyDroppedURLs() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-drop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let txtURL = tempDir.appendingPathComponent("chapter1.txt")
        let bakURL = tempDir.appendingPathComponent("26-12-05#01-02-03.bak")
        let img10 = tempDir.appendingPathComponent("10.png")
        let img2 = tempDir.appendingPathComponent("2.png")
        let pdfURL = tempDir.appendingPathComponent("manual.pdf")
        for url in [txtURL, bakURL, img10, img2, pdfURL] {
            try Data("x".utf8).write(to: url)
        }

        XCTAssertEqual(ProjectImageScanner.classifyDroppedURLs([txtURL]), .translationFile(txtURL))
        XCTAssertEqual(ProjectImageScanner.classifyDroppedURLs([img2, bakURL]), .backupFile(bakURL))
        XCTAssertEqual(ProjectImageScanner.classifyDroppedURLs([tempDir]), .directory(tempDir))
        XCTAssertEqual(ProjectImageScanner.classifyDroppedURLs([img10, img2]), .imageFiles([img2, img10]))
        XCTAssertEqual(ProjectImageScanner.classifyDroppedURLs([pdfURL]), .unsupported)
    }

    @MainActor
    func testCreateNewTranslationFileImmediateSaveShuttleReorderAndExternalConflictResolutions() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let projectDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-proj-\(UUID().uuidString)", isDirectory: true)
        let externalDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-ext-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: projectDir)
            try? FileManager.default.removeItem(at: externalDir)
        }

        for name in ["001.jpg", "002.jpg", "003.jpg"] {
            try Data("orig-\(name)".utf8).write(to: projectDir.appendingPathComponent(name))
        }
        let externalNew = externalDir.appendingPathComponent("004.png")
        let externalConflictA = externalDir.appendingPathComponent("001.jpg")
        let externalConflictB = externalDir.appendingPathComponent("003.jpg")
        try Data("new-img".utf8).write(to: externalNew)
        try Data("incoming-001".utf8).write(to: externalConflictA)
        try Data("incoming-003".utf8).write(to: externalConflictB)

        // Fresh ViewModel starts completely blank (no fake sample page!)
        let vm = WorkspaceViewModel(settingsStore: store)
        XCTAssertTrue(vm.snapshot.pages.isEmpty)
        XCTAssertFalse(vm.snapshot.isDirty)
        XCTAssertFalse(vm.snapshot.canUndo)

        // Step 1 of New Translation: opens dual-pane picture picker WITHOUT writing any file to disk yet!
        let newDocURL = projectDir.appendingPathComponent("chapter01.txt")
        vm.beginNewTranslationPictureSelection(targetFileURL: newDocURL, format: .lpText)
        XCTAssertFalse(FileManager.default.fileExists(atPath: newDocURL.path))
        XCTAssertNil(vm.currentFileURL)
        if case .newProject(let dir, let targetURL, let fmt, let imgs) = vm.projectPicturesSheetMode {
            XCTAssertEqual(dir.standardizedFileURL, projectDir.standardizedFileURL)
            XCTAssertEqual(targetURL.standardizedFileURL, newDocURL.standardizedFileURL)
            XCTAssertEqual(fmt, .lpText)
            XCTAssertEqual(imgs, ["001.jpg", "002.jpg", "003.jpg"])
        } else {
            XCTFail("Expected .newProject dual-pane sheet holding deferred target file")
        }

        // If user cancels Step 2 without selecting pictures -> zero orphan file on disk!
        vm.projectPicturesSheetMode = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: newDocURL.path))
        XCTAssertTrue(vm.snapshot.pages.isEmpty)

        // Step 2 confirmed with ["002.jpg", "001.jpg"] -> NOW writes cleanly to disk with clean undo stack!
        XCTAssertTrue(
            vm.finalizeNewTranslationFile(
                at: newDocURL,
                format: .lpText,
                directoryURL: projectDir,
                selectedImageNames: ["002.jpg", "001.jpg"]
            )
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: newDocURL.path))
        XCTAssertEqual(vm.currentFileURL?.standardizedFileURL, newDocURL.standardizedFileURL)
        XCTAssertEqual(vm.imagesDirectoryURL?.standardizedFileURL, projectDir.standardizedFileURL)
        XCTAssertEqual(vm.snapshot.pages.map(\.name), ["002.jpg", "001.jpg"])
        XCTAssertFalse(vm.snapshot.isDirty)
        XCTAssertFalse(vm.snapshot.canUndo)

        // Verify persisted file on disk actually holds the chosen pages in order
        let persisted = try DocumentSession.fromFile(path: newDocURL.path)
        XCTAssertEqual(persisted.snapshot().pages.map(\.name), ["002.jpg", "001.jpg"])

        // Add label on 001.jpg, then reorder to ["001.jpg", "003.jpg"] (dropping 002.jpg) -> single-step undo!
        vm.selectPage(1)
        vm.addLabel(x: 0.25, y: 0.25, translation: "保留这页的译文")
        vm.applyProjectPictureSelection(
            directoryURL: projectDir,
            selectedImageNames: ["001.jpg", "003.jpg"]
        )
        XCTAssertEqual(vm.snapshot.pages.map(\.name), ["001.jpg", "003.jpg"])
        XCTAssertEqual(vm.snapshot.pages[0].labels.first?.translation, "保留这页的译文")

        // Single undo atomically restores 002.jpg AND original order, then redo puts ["001.jpg", "003.jpg"] back
        vm.undo()
        XCTAssertEqual(vm.snapshot.pages.map(\.name), ["002.jpg", "001.jpg"])
        XCTAssertEqual(vm.snapshot.pages[1].labels.first?.translation, "保留这页的译文")
        vm.redo()
        XCTAssertEqual(vm.snapshot.pages.map(\.name), ["001.jpg", "003.jpg"])

        // Import external images: 004.png copies directly; 001.jpg & 003.jpg queue interactive conflicts
        vm.importExternalImageURLs([externalNew, externalConflictA, externalConflictB])
        XCTAssertEqual(vm.snapshot.pages.map(\.name), ["001.jpg", "003.jpg", "004.png"])
        XCTAssertEqual(vm.pendingImageConflictCount, 2)
        XCTAssertEqual(vm.activeImageConflict?.filename, "001.jpg")

        // Resolve conflict 1 (001.jpg) with Auto-Rename -> both 001.jpg and 001_1.jpg coexist!
        vm.resolveActiveImageConflict(.autoRenameIncoming)
        XCTAssertTrue(vm.snapshot.pages.map(\.name).contains("001_1.jpg"))
        XCTAssertEqual(try Data(contentsOf: projectDir.appendingPathComponent("001.jpg")), Data("orig-001.jpg".utf8))
        XCTAssertEqual(try Data(contentsOf: projectDir.appendingPathComponent("001_1.jpg")), Data("incoming-001".utf8))

        // Resolve conflict 2 (003.jpg) with Replace -> overwrites 003.jpg cleanly
        XCTAssertEqual(vm.activeImageConflict?.filename, "003.jpg")
        vm.resolveActiveImageConflict(.replaceWithIncoming)
        XCTAssertNil(vm.activeImageConflict)
        XCTAssertEqual(try Data(contentsOf: projectDir.appendingPathComponent("003.jpg")), Data("incoming-003".utf8))
    }

    @MainActor
    func testSmartPictureFilenameRemappingAndSwapSafeRename() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-remap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Local folder has 001.jpg (exact), 02.jpg (002.jpg -> 02.jpg), 003.jpg (003.png -> 003.jpg)
        for name in ["001.jpg", "02.jpg", "003.jpg"] {
            try Data("img".utf8).write(to: dir.appendingPathComponent(name))
        }

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.createNewDocumentFromFolder(
            directoryURL: dir,
            selectedImageNames: ["001.jpg", "002.jpg", "003.png"]
        )
        vm.selectPage(1)
        vm.addLabel(x: 0.4, y: 0.4, translation: "第二页译文不丢失")
        XCTAssertEqual(vm.missingPageCountOnDisk, 2)

        let suggestions = PictureMatchingService.suggestRemaps(
            pages: vm.snapshot.pages,
            availableImages: ProjectImageScanner.scanImageFilenames(in: dir)
        )
        XCTAssertEqual(suggestions.count, 2)
        let s1 = try XCTUnwrap(suggestions.first(where: { $0.originalName == "002.jpg" }))
        XCTAssertEqual(s1.suggestedName, "02.jpg")
        XCTAssertEqual(s1.confidence, .numericMatch)

        let s2 = try XCTUnwrap(suggestions.first(where: { $0.originalName == "003.png" }))
        XCTAssertEqual(s2.suggestedName, "003.jpg")
        XCTAssertEqual(s2.confidence, .exactStem)

        let remapDict = Dictionary(uniqueKeysWithValues: suggestions.map { (Int($0.pageIndex), $0.suggestedName) })
        vm.applyPictureRemaps(targetNamesByPageIndex: remapDict)

        XCTAssertEqual(vm.snapshot.pages.map(\.name), ["001.jpg", "02.jpg", "003.jpg"])
        XCTAssertEqual(vm.missingPageCountOnDisk, 0)
        XCTAssertEqual(vm.snapshot.pages[1].labels.first?.translation, "第二页译文不丢失")

        // Single undo reverts ALL remapped pages atomically!
        vm.undo()
        XCTAssertEqual(vm.snapshot.pages.map(\.name), ["001.jpg", "002.jpg", "003.png"])
        XCTAssertEqual(vm.missingPageCountOnDisk, 2)
        vm.redo()
        XCTAssertEqual(vm.snapshot.pages.map(\.name), ["001.jpg", "02.jpg", "003.jpg"])
        XCTAssertEqual(vm.missingPageCountOnDisk, 0)

        // Direct swap rename (page 0 <-> page 1) succeeds in ONE undo step with zero temp placeholder names
        vm.applyPictureRemaps(targetNamesByPageIndex: [0: "02.jpg", 1: "001.jpg"])
        XCTAssertEqual(vm.snapshot.pages.map(\.name), ["02.jpg", "001.jpg", "003.jpg"])
        vm.undo()
        XCTAssertEqual(vm.snapshot.pages.map(\.name), ["001.jpg", "02.jpg", "003.jpg"])
    }

    @MainActor
    func testFullProjectSearchReplaceAndSingleStepUndo() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let vm = WorkspaceViewModel(settingsStore: store)
        let dir = FileManager.default.temporaryDirectory
        vm.createNewDocumentFromFolder(directoryURL: dir, selectedImageNames: ["p1.jpg", "p2.jpg"])

        vm.selectPage(0)
        vm.addLabel(x: 0.2, y: 0.2, translation: "Hello world, hello!")
        vm.addLabel(x: 0.4, y: 0.4, translation: "No match here")
        vm.selectPage(1)
        vm.addLabel(x: 0.3, y: 0.3, translation: "Say HELLO again")

        // 1. Literal case-insensitive search across all pages
        vm.openSearchReplaceBar()
        vm.searchIgnoreCase = true
        vm.searchUseRegex = false
        vm.searchQuery = "hello"
        vm.refreshSearchMatches(autoJumpToFirst: false)

        XCTAssertNil(vm.searchRegexError)
        XCTAssertEqual(vm.searchMatches.count, 3)
        XCTAssertEqual(vm.searchMatches[0].pageIndex, 0)
        XCTAssertEqual(vm.searchMatches[2].pageIndex, 1)

        // Case-sensitive narrows to 1 match
        vm.searchIgnoreCase = false
        vm.refreshSearchMatches(autoJumpToFirst: false)
        XCTAssertEqual(vm.searchMatches.count, 1)
        XCTAssertEqual(vm.searchMatches[0].matchedText, "hello")

        // 2. Navigation with wrap-around
        vm.searchIgnoreCase = true
        vm.searchWrapAround = true
        vm.refreshSearchMatches(autoJumpToFirst: false)
        vm.jumpToSearchMatch(at: 2)
        XCTAssertEqual(vm.selectedPageIndex, 1)
        XCTAssertEqual(vm.selectedLabelIndex, 0)
        XCTAssertEqual(vm.editorSelectionRequest?.range, NSRange(location: 4, length: 5))

        vm.findNextSearchMatch()
        XCTAssertEqual(vm.currentSearchMatchIndex, 0)
        XCTAssertEqual(vm.selectedPageIndex, 0)

        vm.findPreviousSearchMatch()
        XCTAssertEqual(vm.currentSearchMatchIndex, 2)
        XCTAssertEqual(vm.selectedPageIndex, 1)

        // 3. Single replace with replacement containing search query (no infinite loop!)
        vm.jumpToSearchMatch(at: 0) // "Hello" at offset 0 on p1 label 0
        vm.replaceQuery = "Hello!"
        vm.replaceCurrentSearchMatch()
        XCTAssertEqual(vm.snapshot.pages[0].labels[0].translation, "Hello! world, hello!")
        // Next match should advance past "Hello!" to the second "hello" in the same label
        XCTAssertEqual(vm.currentSearchMatchIndex, 1)
        XCTAssertEqual(vm.searchMatches[1].utf16Range, NSRange(location: 14, length: 5))

        // 4. Regex Replace All with capture group + single-step Undo
        vm.searchUseRegex = true
        vm.searchIgnoreCase = true
        vm.searchQuery = "(hello)!?"
        vm.replaceQuery = "[$1]"
        vm.refreshSearchMatches(autoJumpToFirst: false)
        XCTAssertEqual(vm.searchMatches.count, 3)

        vm.replaceAllSearchMatches()
        XCTAssertEqual(vm.snapshot.pages[0].labels[0].translation, "[Hello] world, [hello]")
        XCTAssertEqual(vm.snapshot.pages[1].labels[0].translation, "Say [HELLO] again")
        XCTAssertEqual(vm.localizedUndoDescription, "查找并全部替换")

        // Single undo reverts BOTH pages at once
        vm.undo()
        XCTAssertEqual(vm.snapshot.pages[0].labels[0].translation, "Hello! world, hello!")
        XCTAssertEqual(vm.snapshot.pages[1].labels[0].translation, "Say HELLO again")

        // 5. Invalid regex produces error cleanly without crashing
        vm.searchQuery = "[unclosed"
        vm.refreshSearchMatches(autoJumpToFirst: false)
        XCTAssertNotNil(vm.searchRegexError)
        XCTAssertTrue(vm.searchMatches.isEmpty)
    }

    func testReservedSearchShortcutConflictsAndLocalization() {
        var bindings = Dictionary(
            uniqueKeysWithValues: ShortcutActionID.allCases.map { ($0, $0.defaultBinding) }
        )
        bindings[.labelMarkToggle] = KeyBinding(key: .character("f"), command: true)
        let conflicts = ShortcutConflictDetector.detectConflicts(in: bindings)
        XCTAssertTrue(conflicts.contains { $0.contains("⌘F") })

        bindings[.labelMarkToggle] = KeyBinding(key: .character("g"), command: true)
        let gConflicts = ShortcutConflictDetector.detectConflicts(in: bindings)
        XCTAssertTrue(gConflicts.contains { $0.contains("⌘G") })

        XCTAssertEqual(L10n.t("menu.edit.find_replace", language: .zhHans), "查找与替换…")
        XCTAssertEqual(L10n.t("menu.edit.find_replace", language: .zhHant), "尋找與取代…")
        XCTAssertEqual(L10n.t("menu.edit.find_replace", language: .english), "Find and Replace…")
        XCTAssertEqual(L10n.localizeCommandDescription("查找并全部替换", language: .english), "Find & Replace All")
    }

    func testProjectPicturesShuttleStateSelectionFilterAndTransfers() {
        var shuttle = ProjectPicturesShuttleState(
            unselectedImages: ["001.jpg", "002.jpg", "003.jpg", "010.jpg"],
            selectedImages: []
        )

        // Single selection -> move right via `>`
        XCTAssertFalse(shuttle.hasVisibleLeftSelection)
        shuttle.leftSelection = ["002.jpg"]
        XCTAssertTrue(shuttle.hasVisibleLeftSelection)
        shuttle.moveSelectedLeftToRight()
        XCTAssertEqual(shuttle.selectedImages, ["002.jpg"])
        XCTAssertEqual(shuttle.unselectedImages, ["001.jpg", "003.jpg", "010.jpg"])
        XCTAssertTrue(shuttle.leftSelection.isEmpty)

        // Filter hides selected item -> `>` must report no visible selection and move nothing
        shuttle.leftSelection = ["001.jpg"]
        shuttle.filterText = "010"
        XCTAssertEqual(shuttle.filteredLeft, ["010.jpg"])
        XCTAssertFalse(shuttle.hasVisibleLeftSelection)
        shuttle.moveSelectedLeftToRight()
        XCTAssertEqual(shuttle.selectedImages, ["002.jpg"])
        XCTAssertEqual(shuttle.leftSelection, ["001.jpg"])

        // Double-click / primaryAction moves the clicked visible item without disturbing hidden selection
        shuttle.moveItemsToRight(["010.jpg"])
        XCTAssertEqual(shuttle.selectedImages, ["002.jpg", "010.jpg"])
        XCTAssertEqual(shuttle.unselectedImages, ["001.jpg", "003.jpg"])

        // Clear filter and multi-select transfer preserves natural order
        shuttle.filterText = ""
        shuttle.leftSelection = ["003.jpg", "001.jpg"]
        shuttle.moveSelectedLeftToRight()
        XCTAssertEqual(shuttle.selectedImages, ["002.jpg", "010.jpg", "001.jpg", "003.jpg"])
        XCTAssertTrue(shuttle.unselectedImages.isEmpty)

        // Right-pane reorder (single selection only)
        shuttle.rightSelection = ["001.jpg"]
        XCTAssertTrue(shuttle.canMoveRightSelection(delta: -1))
        shuttle.moveRightSelection(delta: -1)
        XCTAssertEqual(shuttle.selectedImages, ["002.jpg", "001.jpg", "010.jpg", "003.jpg"])

        // Moving back to left naturally sorts on-disk images and drops missing-on-disk ones
        let onDisk: Set<String> = ["001.jpg", "002.jpg", "003.jpg"]
        shuttle.moveItemsToLeft(["010.jpg", "002.jpg"], existsOnDisk: { onDisk.contains($0) })
        XCTAssertEqual(shuttle.selectedImages, ["001.jpg", "003.jpg"])
        XCTAssertEqual(shuttle.unselectedImages, ["002.jpg"])
    }

    @MainActor
    func testProjectPicturesSheetNativeTableViewWiring() throws {
        let (store, suiteName) = try makeIsolatedStore()
        defer { cleanupDefaults(suiteName) }

        let projectDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-sheet-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: projectDir) }

        for name in ["001.jpg", "002.jpg", "003.jpg"] {
            try Data("img-\(name)".utf8).write(to: projectDir.appendingPathComponent(name))
        }

        let vm = WorkspaceViewModel(settingsStore: store)
        let mode = ProjectPicturesSheetMode.newProject(
            directory: projectDir,
            targetFileURL: projectDir.appendingPathComponent("test.txt"),
            targetFormat: .lpText,
            availableImages: ["001.jpg", "002.jpg", "003.jpg"]
        )

        let hostingView = NSHostingView(rootView: ProjectPicturesSheet(mode: mode, viewModel: vm))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))

        func findDescendants<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
            var results: [T] = []
            if let match = root as? T {
                results.append(match)
            }
            for sub in root.subviews {
                results.append(contentsOf: findDescendants(of: type, in: sub))
            }
            return results
        }

        let tables = findDescendants(of: NSTableView.self, in: hostingView)
        XCTAssertEqual(tables.count, 1, "Left unselected list should mount an NSTableView while right pane is empty")
        let leftTable = try XCTUnwrap(tables.first)
        XCTAssertEqual(leftTable.numberOfRows, 3)
        XCTAssertTrue(leftTable.allowsMultipleSelection)
        XCTAssertNotNil(leftTable.doubleAction, "Native primaryAction should wire NSTableView.doubleAction")

        // Verify no row subview installs a competing double-click gesture recognizer that would swallow single clicks
        for row in 0..<leftTable.numberOfRows {
            if let rowView = leftTable.rowView(atRow: row, makeIfNecessary: true) {
                let allRowSubviews = findDescendants(of: NSView.self, in: rowView)
                for subview in allRowSubviews {
                    let competingDoubleClick = subview.gestureRecognizers.contains { gr in
                        (gr as? NSClickGestureRecognizer)?.numberOfClicksRequired == 2
                    }
                    XCTAssertFalse(
                        competingDoubleClick,
                        "Row subview \(Swift.type(of: subview)) must not attach a TapGesture(count: 2) that hijacks NSTableView selection"
                    )
                }
            }
        }

        leftTable.selectRowIndexes(IndexSet([0, 2]), byExtendingSelection: false)
        XCTAssertEqual(leftTable.selectedRowIndexes, IndexSet([0, 2]))
    }
}
