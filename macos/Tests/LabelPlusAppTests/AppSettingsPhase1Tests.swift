import AppKit
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class AppSettingsPhase1Tests: XCTestCase {
    @MainActor
    func testSettingsStorePersistenceLigatureExportTemplateAndShortcutConflicts() throws {
        let suiteName = "com.labelplus.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(userDefaults: defaults, storageKey: "test_settings")
        // Default shortcuts must have zero conflicts
        XCTAssertTrue(ShortcutConflictDetector.detectConflicts(in: store.shortcuts).isEmpty)

        // Mutate settings and verify reload from UserDefaults
        store.defaultSaveFormat = .meoJson
        store.editorFontSize = 22
        store.showStatsBar = false
        store.presetGroups = [
            PresetGroupItem(name: "台词", colorHex: "#123456", createOnNew: true),
            PresetGroupItem(name: "注释", colorHex: "#AABBCC", createOnNew: false),
            PresetGroupItem(name: "拟声", colorHex: "#654321", createOnNew: true),
        ]
        store.useExportNameTemplate = true
        store.exportNameTemplate = "%PROJECT%_%FILE%:test*?"
        store.inputModeDefaultViewMode = .group
        store.labelModeDefaultViewMode = .index
        store.newPictureScaleStrategy = .fitWindow
        store.useWheelToScale = true
        store.instantTranslate = true
        store.labelRadius = 30
        store.labelColorOpacity = 0.65
        store.labelTextOpaque = true
        store.labelSelectedStroke = false
        store.flushPendingPersistence()

        let reloaded = AppSettingsStore(userDefaults: defaults, storageKey: "test_settings")
        XCTAssertEqual(reloaded.defaultSaveFormat, .meoJson)
        XCTAssertEqual(reloaded.editorFontSize, 22)
        XCTAssertFalse(reloaded.showStatsBar)
        XCTAssertEqual(reloaded.engineCreationPresets.map(\.name), ["台词", "拟声"])
        XCTAssertEqual(reloaded.engineColorMatchingPresets.map(\.name), ["台词", "注释", "拟声"])
        // Illegal characters (:, *, ?) stripped automatically
        XCTAssertEqual(reloaded.exportNameTemplate, "%PROJECT%_%FILE%test")
        XCTAssertEqual(reloaded.inputModeDefaultViewMode, .group)
        XCTAssertEqual(reloaded.labelModeDefaultViewMode, .index)
        XCTAssertEqual(reloaded.newPictureScaleStrategy, .fitWindow)
        XCTAssertTrue(reloaded.useWheelToScale)
        XCTAssertTrue(reloaded.instantTranslate)
        XCTAssertEqual(reloaded.labelRadius, 30)
        XCTAssertEqual(reloaded.labelColorOpacity, 0.65, accuracy: 0.001)
        XCTAssertTrue(reloaded.labelTextOpaque)
        XCTAssertFalse(reloaded.labelSelectedStroke)

        // Ligature engine matching
        let text1 = "今天天气真好\\star" as NSString
        let match1 = try XCTUnwrap(
            LigatureEngine.matchReplacement(
                in: text1,
                caretLocation: text1.length,
                rules: reloaded.ligatureRules
            )
        )
        XCTAssertEqual(text1.replacingCharacters(in: match1.replaceRange, with: match1.replacement), "今天天气真好☆")

        let text2 = "\\(" as NSString
        let match2 = try XCTUnwrap(
            LigatureEngine.matchReplacement(
                in: text2,
                caretLocation: text2.length,
                rules: reloaded.ligatureRules
            )
        )
        XCTAssertEqual(text2.replacingCharacters(in: match2.replaceRange, with: match2.replacement), "「")

        // Long prefix with emoji surrogate pair straddling the 17-UTF-16-unit fast-path window boundary
        let text3 = "前置文本😀12345678901\\star" as NSString
        let match3 = try XCTUnwrap(
            LigatureEngine.matchReplacement(
                in: text3,
                caretLocation: text3.length,
                rules: reloaded.ligatureRules
            )
        )
        XCTAssertEqual(text3.replacingCharacters(in: match3.replaceRange, with: match3.replacement), "前置文本😀12345678901☆")
        XCTAssertNil(
            LigatureEngine.matchReplacement(
                in: "这是一段不含反斜杠的普通长译文" as NSString,
                caretLocation: 15,
                rules: reloaded.ligatureRules
            )
        )

        // Unified quickInputPhrases derives from ligatureRules (including quick-input-only empty-trigger items)
        XCTAssertTrue(reloaded.quickInputPhrases.contains("☆"))
        XCTAssertTrue(reloaded.quickInputPhrases.contains("♥"))
        reloaded.ligatureRules = [
            LigatureRuleItem(trigger: "star", replacement: "☆", showInQuickInput: true),
            LigatureRuleItem(trigger: "hidden", replacement: "※", showInQuickInput: false),
            LigatureRuleItem(trigger: "", replacement: "纯快捷短语", showInQuickInput: true),
            LigatureRuleItem(trigger: "dup", replacement: "☆", showInQuickInput: true),
        ]
        XCTAssertEqual(reloaded.quickInputPhrases, ["☆", "纯快捷短语"])
        XCTAssertTrue(LigatureEngine.detectDuplicateTriggers(in: reloaded.ligatureRules).isEmpty)

        // Legacy persisted JSON with separate `quickInputItems` migrates losslessly into `ligatureRules`
        let legacyJSON = """
        {
            "ligatureRules": [
                {"id": "\(UUID().uuidString)", "trigger": "star", "replacement": "☆"},
                {"id": "\(UUID().uuidString)", "trigger": "cc", "replacement": "◎"}
            ],
            "quickInputItems": [
                {"id": "\(UUID().uuidString)", "text": "☆"},
                {"id": "\(UUID().uuidString)", "text": "自定义短语"}
            ]
        }
        """
        let legacySuite = "com.labelplus.legacy_quick.\(UUID().uuidString)"
        let legacyDefaults = try XCTUnwrap(UserDefaults(suiteName: legacySuite))
        defer { UserDefaults(suiteName: legacySuite)?.removePersistentDomain(forName: legacySuite) }
        legacyDefaults.set(Data(legacyJSON.utf8), forKey: "settings")
        let migratedStore = AppSettingsStore(
            userDefaults: legacyDefaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        XCTAssertEqual(migratedStore.ligatureRules.count, 3)
        XCTAssertTrue(migratedStore.ligatureRules[0].showInQuickInput)
        XCTAssertFalse(migratedStore.ligatureRules[1].showInQuickInput)
        XCTAssertEqual(migratedStore.ligatureRules[2].trigger, "")
        XCTAssertEqual(migratedStore.ligatureRules[2].replacement, "自定义短语")
        XCTAssertTrue(migratedStore.ligatureRules[2].showInQuickInput)
        XCTAssertEqual(migratedStore.quickInputPhrases, ["☆", "自定义短语"])

        // Export template substitution
        let exportBase = ExportTemplateFormatter.resolveBaseName(
            useTemplate: true,
            template: "%PROJECT% - %FILE% (%DIR%)",
            currentFileURL: URL(fileURLWithPath: "/Work/Ep03/raw_trans.txt"),
            imagesDirectoryURL: URL(fileURLWithPath: "/Work/MangaCh03")
        )
        XCTAssertEqual(exportBase, "MangaCh03 - raw_trans (Ep03)")

        // Shortcut conflict detection: bare digit, system shortcut, duplicate, and unsafe global menu keys
        XCTAssertFalse(reloaded.updateShortcut(.picPrevCanvas, to: KeyBinding(key: .character("3"))).isEmpty)
        XCTAssertFalse(reloaded.updateShortcut(.picPrevCanvas, to: KeyBinding(key: .character("s"), command: true)).isEmpty)
        XCTAssertFalse(reloaded.updateShortcut(.picNextCanvas, to: KeyBinding(key: .character("q"))).isEmpty)

        // Review #2: Global menu shortcuts must reject bare keys, Shift+letter, Option+letter, and ⇧⌘M fallback
        XCTAssertFalse(reloaded.updateShortcut(.labelPrev, to: KeyBinding(key: .space)).isEmpty)
        XCTAssertFalse(reloaded.updateShortcut(.labelPrev, to: KeyBinding(key: .character("a"), shift: true)).isEmpty)
        XCTAssertFalse(reloaded.updateShortcut(.labelPrev, to: KeyBinding(key: .character("a"), option: true)).isEmpty)
        XCTAssertFalse(reloaded.updateShortcut(.labelPrev, to: KeyBinding(key: .character("m"), command: true, shift: true)).isEmpty)

        // Safe global menu shortcuts succeed (⌃+key, ⌘+key, ⌥+nav key)
        XCTAssertTrue(reloaded.updateShortcut(.labelPrev, to: KeyBinding(key: .character("p"), control: true)).isEmpty)
        // Once modeToggle uses a safe menu shortcut (⌘K), ⇧⌘M fallback is released and usable
        XCTAssertTrue(reloaded.updateShortcut(.modeToggle, to: KeyBinding(key: .character("k"), command: true)).isEmpty)
        XCTAssertTrue(reloaded.updateShortcut(.exportCurrentPageLP, to: KeyBinding(key: .character("m"), command: true, shift: true)).isEmpty)

        // Canvas-scoped single key remains allowed
        XCTAssertTrue(reloaded.updateShortcut(.picPrevCanvas, to: KeyBinding(key: .character("a"))).isEmpty)
        XCTAssertEqual(reloaded.binding(for: .picPrevCanvas), KeyBinding(key: .character("a")))
    }

    @MainActor
    func testWorkspaceViewModelPresetGroupsModeSyncAndUndoSafeMarks() throws {
        let suiteName = "com.labelplus.vmtests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(userDefaults: defaults, storageKey: "vm_settings")
        store.presetGroups = [
            PresetGroupItem(name: "对白", colorHex: "AA0011", createOnNew: true),
            PresetGroupItem(name: "旁白", colorHex: "22BB33", createOnNew: true),
            PresetGroupItem(name: "后期", colorHex: "4455CC", createOnNew: false),
        ]
        store.defaultSaveFormat = .meoJson
        store.inputModeDefaultViewMode = .index
        store.labelModeDefaultViewMode = .group

        let vm = WorkspaceViewModel(settingsStore: store)
        vm.newDocument()
        XCTAssertFalse(vm.snapshot.isDirty)
        XCTAssertFalse(vm.snapshot.canUndo)
        XCTAssertEqual(vm.snapshot.sourceFormat, .meoJson)
        XCTAssertEqual(vm.snapshot.categories.map(\.name), ["对白", "旁白"])
        XCTAssertEqual(vm.snapshot.categories.map(\.colorHex), ["AA0011", "22BB33"])

        // Mode toggle syncs configured default viewMode
        XCTAssertEqual(vm.workMode, .label)
        XCTAssertEqual(vm.viewMode, .group)
        vm.toggleWorkMode()
        XCTAssertEqual(vm.workMode, .input)
        XCTAssertEqual(vm.viewMode, .index)

        // Digit group selection
        XCTAssertTrue(vm.selectCategoryByNumber(2))
        XCTAssertEqual(vm.activeCategoryIndex, 1)
        XCTAssertFalse(vm.selectCategoryByNumber(9))

        // Review #3: Mark #2 -> Delete #1 -> Undo delete #1 -> mark MUST remain strictly on #2 (not #1!)
        vm.addPage(name: "p01.jpg")
        vm.addLabel(x: 0.2, y: 0.2, categoryIndex: 0, translation: "第一条")
        vm.addLabel(x: 0.4, y: 0.4, categoryIndex: 1, translation: "第二条")
        let id1 = try XCTUnwrap(vm.currentPage?.labels[0].runtimeId)
        let id2 = try XCTUnwrap(vm.currentPage?.labels[1].runtimeId)

        vm.selectLabel(1)
        vm.toggleMarkOnSelectedLabel()
        XCTAssertFalse(vm.isLabelMarked(runtimeID: id1))
        XCTAssertTrue(vm.isLabelMarked(runtimeID: id2))

        // Delete #1: #2 shifts to index 0 and stays marked
        vm.removeLabel(at: 0)
        XCTAssertEqual(vm.currentPage?.labels.count, 1)
        XCTAssertEqual(vm.currentPage?.labels[0].runtimeId, id2)
        XCTAssertTrue(vm.isLabelMarked(runtimeID: id2))

        // Undo delete #1: #1 returns at index 0 UNMARKED, #2 returns at index 1 MARKED
        vm.undo()
        XCTAssertEqual(vm.currentPage?.labels[0].runtimeId, id1)
        XCTAssertEqual(vm.currentPage?.labels[1].runtimeId, id2)
        XCTAssertFalse(vm.isLabelMarked(runtimeID: id1))
        XCTAssertTrue(vm.isLabelMarked(runtimeID: id2))

        // Delete marked #2 then undo -> mark on #2 is restored automatically
        vm.removeLabel(at: 1)
        vm.undo()
        XCTAssertEqual(vm.currentPage?.labels[1].runtimeId, id2)
        XCTAssertTrue(vm.isLabelMarked(runtimeID: id2))

        // Reorder #2 to index 0, undo, redo -> mark follows #2 at every step
        vm.selectLabel(1)
        vm.moveSelectedLabelIndex(delta: -1)
        XCTAssertEqual(vm.currentPage?.labels[0].runtimeId, id2)
        XCTAssertTrue(vm.isLabelMarked(runtimeID: id2))
        vm.undo()
        XCTAssertEqual(vm.currentPage?.labels[1].runtimeId, id2)
        XCTAssertTrue(vm.isLabelMarked(runtimeID: id2))
        vm.redo()
        XCTAssertEqual(vm.currentPage?.labels[0].runtimeId, id2)
        XCTAssertTrue(vm.isLabelMarked(runtimeID: id2))

        // Opening colorless LP file applies preset colors ("后期" -> 4455CC) without marking dirty
        let tmpDir = FileManager.default.temporaryDirectory
        let lpURL = tmpDir.appendingPathComponent("preset_color_\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: lpURL) }

        let lpContent = """
        1,0
        -
        对白
        后期
        -
        备注


        >>>>>>>>[01.jpg]<<<<<<<<
        ----------------[1]----------------[0.3000,0.4000,2]
        嵌字说明

        """
        try lpContent.write(to: lpURL, atomically: true, encoding: .utf8)

        vm.discardChangesAndReset()
        vm.openFile(url: lpURL, skipUnsavedCheck: true)
        XCTAssertFalse(vm.snapshot.isDirty)
        XCTAssertFalse(vm.snapshot.canUndo)
        XCTAssertEqual(vm.snapshot.categories[0].colorHex, "AA0011")
        XCTAssertEqual(vm.snapshot.categories[1].colorHex, "4455CC")
    }

    @MainActor
    func testWorkspaceWindowIsolationAndDigitSequencerTimeoutAndZeroGuard() {
        // Review #1: Settings windows (regardless of localized dynamic tab titles like "快捷键") are never workspace windows
        let delegate = AppDelegate()
        let workspaceWin = NSWindow()
        workspaceWin.title = "未命名翻译.txt - LabelPlus"
        delegate.registerWorkspaceWindow(workspaceWin)
        XCTAssertTrue(delegate.isWorkspaceWindow(workspaceWin))

        let settingsWin = NSWindow()
        settingsWin.title = "快捷键"
        settingsWin.identifier = NSUserInterfaceItemIdentifier("com_apple_SwiftUI_Settings_window")
        delegate.registerWorkspaceWindow(settingsWin)
        XCTAssertFalse(delegate.isWorkspaceWindow(settingsWin))

        // Closing the last workspace window automatically closes open Settings windows
        final class CloseSpyWindow: NSWindow {
            var didClose = false
            override var isVisible: Bool { true }
            override func close() {
                didClose = true
            }
        }
        let spySettings = CloseSpyWindow()
        spySettings.identifier = NSUserInterfaceItemIdentifier("com_apple_SwiftUI_Settings_window")
        delegate.registerSettingsWindow(spySettings)
        XCTAssertFalse(delegate.isWorkspaceWindow(spySettings))

        let spyAbout = CloseSpyWindow()
        spyAbout.title = "关于 LabelPlus"
        delegate.registerAuxiliaryWindow(spyAbout)
        XCTAssertFalse(delegate.isWorkspaceWindow(spyAbout))

        XCTAssertTrue(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
        var didRequestTerminate = false
        delegate.onTerminateAfterLastWorkspaceWindowClosed = {
            didRequestTerminate = true
        }
        let closedLast = delegate.closeSettingsWindowsIfNoWorkspaceRemains(excluding: workspaceWin)
        XCTAssertTrue(closedLast)
        XCTAssertTrue(spySettings.didClose)
        XCTAssertTrue(spyAbout.didClose)

        delegate.scheduleTerminationAfterLastWorkspaceClosed(excluding: workspaceWin)
        XCTAssertTrue(didRequestTerminate)

        // After confirming close on the last workspace window, applicationShouldTerminate does not double-prompt
        let suiteName = "com.labelplus.terminate.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppSettingsStore(userDefaults: defaults, storageKey: "terminate_settings")
        let dialogs = StubWorkspaceDialogs()
        dialogs.unsavedDecisions = [.cancel]
        let vm = WorkspaceViewModel(settingsStore: store, dialogs: dialogs)
        vm.newDocument()
        vm.addPage(name: "01.jpg")
        vm.addLabel(x: 0.5, y: 0.5, categoryIndex: 0, translation: "测试")
        XCTAssertTrue(vm.snapshot.isDirty)
        delegate.viewModel = vm

        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateNow)
        XCTAssertEqual(dialogs.unsavedConfirmationCount, 0, "Should not re-prompt after workspace window already confirmed close")

        // When a visible workspace window IS open (e.g. direct ⌘Q), applicationShouldTerminate still prompts
        let visibleWorkspace = CloseSpyWindow()
        delegate.registerWorkspaceWindow(visibleWorkspace)
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateCancel)
        XCTAssertEqual(dialogs.unsavedConfirmationCount, 1)

        let randomWin = NSWindow()
        randomWin.title = "通用"
        XCTAssertFalse(delegate.isWorkspaceWindow(randomWin))

        // Review #4: CanvasDigitGroupSequencer timeout and repeated-zero safety
        var seq = CanvasDigitGroupSequencer(timeout: 0.9)
        let t0 = Date(timeIntervalSince1970: 1000)

        // Rapid 0 -> 1 -> 2 selects group 12 and resets
        XCTAssertNil(seq.receiveDigit(0, maxGroupCount: 12, now: t0))
        XCTAssertEqual(seq.receiveDigit(1, maxGroupCount: 12, now: t0.addingTimeInterval(0.1)), 1)
        XCTAssertEqual(seq.receiveDigit(2, maxGroupCount: 12, now: t0.addingTimeInterval(0.2)), 12)
        XCTAssertEqual(seq.buffer, "")

        // Timeout clears stale "01" buffer so later pressing "2" selects group 2, not 12
        XCTAssertNil(seq.receiveDigit(0, maxGroupCount: 12, now: t0.addingTimeInterval(2.0)))
        XCTAssertEqual(seq.receiveDigit(1, maxGroupCount: 12, now: t0.addingTimeInterval(2.1)), 1)
        XCTAssertEqual(seq.buffer, "01")
        XCTAssertEqual(seq.receiveDigit(2, maxGroupCount: 12, now: t0.addingTimeInterval(3.5)), 2)
        XCTAssertEqual(seq.buffer, "")

        // Repeated 0000... never stalls or overflows; subsequent 1 -> 2 still selects 12
        for i in 0..<25 {
            XCTAssertNil(seq.receiveDigit(0, maxGroupCount: 12, now: t0.addingTimeInterval(5.0 + Double(i) * 0.05)))
            XCTAssertEqual(seq.buffer, "0")
        }
        XCTAssertEqual(seq.receiveDigit(1, maxGroupCount: 12, now: t0.addingTimeInterval(6.3)), 1)
        XCTAssertEqual(seq.receiveDigit(2, maxGroupCount: 12, now: t0.addingTimeInterval(6.4)), 12)
    }

    @MainActor
    func testDarkModeCanvasDimSettingsPersistenceAndEffectiveOpacity() throws {
        let suiteName = "com.labelplus.dimtests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(userDefaults: defaults, storageKey: "dim_settings", persistDebounceInterval: 0)
        XCTAssertTrue(store.darkModeCanvasDimEnabled)
        XCTAssertEqual(
            store.darkModeCanvasDimOpacity,
            AppSettingsStore.defaultDarkModeCanvasDimOpacity,
            accuracy: 0.0001
        )

        // Effective opacity is strictly 0 in Light Mode or when disabled
        XCTAssertEqual(
            AppSettingsStore.effectiveCanvasDimOpacity(isDarkMode: false, isEnabled: true, intensity: 0.25),
            0.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            AppSettingsStore.effectiveCanvasDimOpacity(isDarkMode: true, isEnabled: false, intensity: 0.25),
            0.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            AppSettingsStore.effectiveCanvasDimOpacity(isDarkMode: true, isEnabled: true, intensity: 0.25),
            0.25,
            accuracy: 0.0001
        )
        // Clamps out-of-range intensity values safely
        XCTAssertEqual(
            AppSettingsStore.effectiveCanvasDimOpacity(isDarkMode: true, isEnabled: true, intensity: 0.0),
            AppSettingsStore.darkModeCanvasDimOpacityRange.lowerBound,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            AppSettingsStore.effectiveCanvasDimOpacity(isDarkMode: true, isEnabled: true, intensity: 0.95),
            AppSettingsStore.darkModeCanvasDimOpacityRange.upperBound,
            accuracy: 0.0001
        )

        // Mutating out-of-range opacity clamps immediately and persists cleanly
        store.darkModeCanvasDimOpacity = 0.80
        XCTAssertEqual(
            store.darkModeCanvasDimOpacity,
            AppSettingsStore.darkModeCanvasDimOpacityRange.upperBound,
            accuracy: 0.0001
        )
        store.darkModeCanvasDimOpacity = 0.28
        store.darkModeCanvasDimEnabled = false
        store.flushPendingPersistence()

        let reloaded = AppSettingsStore(userDefaults: defaults, storageKey: "dim_settings", persistDebounceInterval: 0)
        XCTAssertFalse(reloaded.darkModeCanvasDimEnabled)
        XCTAssertEqual(reloaded.darkModeCanvasDimOpacity, 0.28, accuracy: 0.0001)
    }

    @MainActor
    func testSelectedLabelHighlightStylePersistenceLegacyMigrationAndRippleTimeline() throws {
        let suiteName = "com.labelplus.rippletests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Default is hybrid ripple
        let store = AppSettingsStore(userDefaults: defaults, storageKey: "highlight_settings", persistDebounceInterval: 0)
        XCTAssertEqual(store.labelSelectedHighlightStyle, .ripple)
        XCTAssertTrue(store.labelSelectedStroke)

        // Switching to classic stroke persists cleanly
        store.labelSelectedHighlightStyle = .stroke
        store.flushPendingPersistence()
        let reloadedStroke = AppSettingsStore(userDefaults: defaults, storageKey: "highlight_settings", persistDebounceInterval: 0)
        XCTAssertEqual(reloadedStroke.labelSelectedHighlightStyle, .stroke)
        XCTAssertTrue(reloadedStroke.labelSelectedStroke)

        // Switching to none persists cleanly
        reloadedStroke.labelSelectedHighlightStyle = .none
        reloadedStroke.flushPendingPersistence()
        let reloadedNone = AppSettingsStore(userDefaults: defaults, storageKey: "highlight_settings", persistDebounceInterval: 0)
        XCTAssertEqual(reloadedNone.labelSelectedHighlightStyle, .none)
        XCTAssertFalse(reloadedNone.labelSelectedStroke)

        // Legacy payload migration: labelSelectedStroke=false without new key -> .none
        let legacyOffJSON = #"{"labelSelectedStroke":false}"#.data(using: .utf8)!
        defaults.set(legacyOffJSON, forKey: "legacy_off")
        let migratedOff = AppSettingsStore(userDefaults: defaults, storageKey: "legacy_off", persistDebounceInterval: 0)
        XCTAssertEqual(migratedOff.labelSelectedHighlightStyle, .none)

        // Legacy payload migration: labelSelectedStroke=true without new key -> .ripple (new default)
        let legacyOnJSON = #"{"labelSelectedStroke":true}"#.data(using: .utf8)!
        defaults.set(legacyOnJSON, forKey: "legacy_on")
        let migratedOn = AppSettingsStore(userDefaults: defaults, storageKey: "legacy_on", persistDebounceInterval: 0)
        XCTAssertEqual(migratedOn.labelSelectedHighlightStyle, .ripple)

        // Pure hybrid single-ring ripple timeline checks
        // Phase 1a (primary burst): expands from >= 1.0x and fades smoothly
        let burstStart = try XCTUnwrap(SelectedLabelRippleTimeline.sample(elapsed: 0.08, colorOpacity: 0.1, pinRadius: 20))
        let burstMid = try XCTUnwrap(SelectedLabelRippleTimeline.sample(elapsed: 0.45, colorOpacity: 0.1, pinRadius: 20))
        XCTAssertGreaterThan(burstMid.scale, burstStart.scale)
        XCTAssertGreaterThan(burstStart.opacity, burstMid.opacity)
        // Even at very low pin opacity (0.1), initial burst stays clearly visible
        XCTAssertGreaterThan(burstStart.opacity, 0.35)

        // Gap between burst1 and burst2 is silent
        XCTAssertNil(SelectedLabelRippleTimeline.sample(elapsed: 0.90, colorOpacity: 0.5, pinRadius: 20))

        // Phase 1b (echo ring) is active and softer than primary burst
        let echoStart = try XCTUnwrap(SelectedLabelRippleTimeline.sample(elapsed: 1.06, colorOpacity: 0.5, pinRadius: 20))
        XCTAssertGreaterThan(echoStart.scale, 1.0)
        XCTAssertLessThan(echoStart.opacity, burstStart.opacity)

        // Brief cadence-matched gap before ambient breathing starts
        XCTAssertNil(SelectedLabelRippleTimeline.sample(elapsed: 1.95, colorOpacity: 0.5, pinRadius: 20))

        // Phase 2 (ambient breathing): matches crisp ~1s cadence, softer than initial burst, with brief gap
        let ambientEarly = try XCTUnwrap(SelectedLabelRippleTimeline.sample(elapsed: 2.15, colorOpacity: 0.5, pinRadius: 20))
        let ambientLate = try XCTUnwrap(SelectedLabelRippleTimeline.sample(elapsed: 2.70, colorOpacity: 0.5, pinRadius: 20))
        XCTAssertGreaterThan(ambientLate.scale, ambientEarly.scale)
        XCTAssertGreaterThan(ambientEarly.opacity, ambientLate.opacity)
        XCTAssertLessThan(ambientEarly.opacity, burstStart.opacity)
        XCTAssertNil(SelectedLabelRippleTimeline.sample(elapsed: 3.00, colorOpacity: 0.5, pinRadius: 20))
        // Next ambient cycle starts cleanly
        XCTAssertNotNil(SelectedLabelRippleTimeline.sample(elapsed: 3.20, colorOpacity: 0.5, pinRadius: 20))
    }
}
