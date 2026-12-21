import AppKit
import Foundation
@testable import LabelPlusApp
import LabelPlusEngine
import XCTest

final class LocalizationAndContractTests: XCTestCase {
    // MARK: - #15 Unified LP Export UTF-8 BOM Contract (Swift FFI)

    func testLpExportAndSaveShareIdenticalUtf8BomBytesOverFFI() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lp-bom-ffi-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let session = DocumentSession()
        let p0 = try session.addPage(name: "01.jpg")
        _ = try session.addLabel(pageIndex: p0, x: 0.2, y: 0.3, categoryIndex: 0, translation: "测试台词")

        // In-memory string exports are canonical BOM-free UTF-8; disk writers consistently prepend single UTF-8 BOM.
        let utf8BOM = Data([0xEF, 0xBB, 0xBF])
        let exported = session.exportLpText()
        XCTAssertFalse(exported.hasPrefix("\u{FEFF}"))
        let pageExported = try session.exportPageLpText(pageIndex: p0)
        XCTAssertFalse(pageExported.hasPrefix("\u{FEFF}"))

        let fullURL = tempDir.appendingPathComponent("full.txt")
        let pageURL = tempDir.appendingPathComponent("page1.txt")
        try session.saveToFile(path: fullURL.path, format: .lpText)
        try session.savePageLpText(pageIndex: p0, path: pageURL.path)

        let fullData = try Data(contentsOf: fullURL)
        let pageData = try Data(contentsOf: pageURL)
        XCTAssertEqual(fullData, utf8BOM + Data(exported.utf8))
        XCTAssertEqual(pageData, utf8BOM + Data(pageExported.utf8))
        XCTAssertFalse(fullData.dropFirst(3).starts(with: utf8BOM))
        XCTAssertFalse(pageData.dropFirst(3).starts(with: utf8BOM))
    }

    // MARK: - #16 Scoped Main-Menu Localization Never Clobbers User Items or Context Menus

    @MainActor
    func testMenuLocalizerProtectsDynamicSubmenusAndContextMenusFromClobbering() {
        let mainMenu = NSMenu(title: "MainMenu")

        // System File menu containing a dynamic "Open Recent" submenu with files named Close / Zoom / Center
        let fileTop = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        let fileSub = NSMenu(title: "File")
        let closeWindow = NSMenuItem(title: "Close Window", action: nil, keyEquivalent: "w")
        fileSub.addItem(closeWindow)

        let recentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let recentSub = NSMenu(title: "Open Recent")
        let userFileClose = NSMenuItem(title: "Close", action: nil, keyEquivalent: "")
        let userFileZoom = NSMenuItem(title: "Zoom", action: nil, keyEquivalent: "")
        let userFileCenter = NSMenuItem(title: "Center", action: nil, keyEquivalent: "")
        recentSub.addItem(userFileClose)
        recentSub.addItem(userFileZoom)
        recentSub.addItem(userFileCenter)
        recentItem.submenu = recentSub
        fileSub.addItem(recentItem)

        fileTop.submenu = fileSub
        mainMenu.addItem(fileTop)

        // Custom SwiftUI Tools menu must NOT be rewritten by AppMenuLocalizer
        let toolsTop = NSMenuItem(title: "Tools", action: nil, keyEquivalent: "")
        let toolsSub = NSMenu(title: "Tools")
        let customZoomItem = NSMenuItem(title: "Zoom", action: nil, keyEquivalent: "")
        toolsSub.addItem(customZoomItem)
        toolsTop.submenu = toolsSub
        mainMenu.addItem(toolsTop)

        AppMenuLocalizer.localizeMainMenu(mainMenu, language: .zhHans)

        // Built-in File system items localized cleanly
        XCTAssertEqual(fileTop.title, "文件")
        XCTAssertEqual(closeWindow.title, "关闭窗口")
        // Dynamic user-content submenu items untouched!
        XCTAssertEqual(userFileClose.title, "Close")
        XCTAssertEqual(userFileZoom.title, "Zoom")
        XCTAssertEqual(userFileCenter.title, "Center")
        // Custom Tools submenu untouched!
        XCTAssertEqual(customZoomItem.title, "Zoom")

        // Context menu outside mainMenu is strictly excluded by ownership check
        let contextMenu = NSMenu(title: "Context")
        contextMenu.addItem(NSMenuItem(title: "Close", action: nil, keyEquivalent: ""))
        contextMenu.addItem(NSMenuItem(title: "Zoom", action: nil, keyEquivalent: ""))
        contextMenu.addItem(NSMenuItem(title: "Center", action: nil, keyEquivalent: ""))
        XCTAssertTrue(AppMenuLocalizer.isMenuOwnedByMainMenu(fileSub, mainMenu: mainMenu))
        XCTAssertFalse(AppMenuLocalizer.isMenuOwnedByMainMenu(contextMenu, mainMenu: mainMenu))
    }

    // MARK: - #32 Tri-Lingual Localization Parity & Dynamic Enums

    func testTrilingualLocalizationTablesHaveFullKeyParityAndLocalizedEnums() {
        let zhHansKeys = L10n.allKeys(for: .zhHans)
        let zhHantKeys = L10n.allKeys(for: .zhHant)
        let enKeys = L10n.allKeys(for: .english)

        XCTAssertFalse(zhHansKeys.isEmpty)
        XCTAssertEqual(zhHansKeys.symmetricDifference(zhHantKeys), [], "zh-Hans and zh-Hant keys must match 100%")
        XCTAssertEqual(zhHansKeys.symmetricDifference(enKeys), [], "zh-Hans and English keys must match 100%")

        // Verify dynamic enums localize cleanly to English (no missing keys or raw key echo)
        for fmt in DefaultSaveFormat.allCases {
            let en = fmt.localizedName(for: .english)
            XCTAssertFalse(en.hasPrefix("enum."))
        }
        for scale in NewPictureScaleStrategy.allCases {
            let en = scale.localizedName(for: .english)
            XCTAssertFalse(en.hasPrefix("enum."))
        }
        for style in LabelSelectedHighlightStyle.allCases {
            let en = style.localizedName(for: .english)
            XCTAssertFalse(en.hasPrefix("enum."))
        }
        for api in ScriptConversionAPI.allCases {
            let en = api.localizedName(for: .english)
            XCTAssertFalse(en.hasPrefix("enum."))
        }
        for action in ShortcutActionID.allCases {
            let en = action.localizedTitle(for: .english)
            XCTAssertFalse(en.hasPrefix("shortcut."))
        }
        for kind in FormatIssueKind.allCases {
            let en = kind.localizedName(for: .english)
            XCTAssertFalse(en.hasPrefix("format."))
        }
        for filter in ReviewFilterMode.allCases {
            let en = filter.localizedName(for: .english)
            XCTAssertFalse(en.hasPrefix("review."))
        }
        XCTAssertEqual(DefaultSaveFormat.lpText.localizedName(for: .english), "LP Text (.txt)")
        XCTAssertEqual(NewPictureScaleStrategy.fitWindow.localizedName(for: .english), "Fit to Window")
        XCTAssertEqual(FormatIssueKind.extraBlankLines.localizedName(for: .english), "Extra blank lines")
        XCTAssertEqual(ReviewFilterMode.changedOnly.localizedName(for: .english), "Changed")

        for theme in AppUITheme.allCases {
            XCTAssertFalse(theme.localizedName(for: .english).hasPrefix("theme."))
            XCTAssertFalse(theme.localizedSubtitle(for: .english).hasPrefix("theme."))
        }
        for stage in DSCanvasStageStyle.allCases {
            XCTAssertFalse(stage.localizedName(for: .english).hasPrefix("ds."))
            XCTAssertFalse(stage.localizedSubtitle(for: .english).hasPrefix("ds."))
            let lightDS = DSAppearance(colorScheme: .light, stageStyle: stage)
            let darkDS = DSAppearance(colorScheme: .dark, stageStyle: stage)
            XCTAssertFalse(lightDS.isDark)
            XCTAssertTrue(darkDS.isDark)
        }
        for pref in DSAppAppearancePreference.allCases {
            XCTAssertFalse(pref.localizedName(for: .english).hasPrefix("ds."))
        }
        for density in DSListDensity.allCases {
            XCTAssertFalse(density.localizedName(for: .english).hasPrefix("ds."))
        }
        for style in DSLabelListStyle.allCases {
            XCTAssertFalse(style.localizedName(for: .english).hasPrefix("ds."))
        }
    }

    @MainActor
    func testUIThemePersistenceAndWorkspaceLiveNotification() throws {
        let suiteName = "com.labelplus.theme.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore(),
            persistDebounceInterval: 0
        )
        XCTAssertEqual(store.uiTheme, .nativeStudio)

        let vm = WorkspaceViewModel(settingsStore: store)
        var notifyCount = 0
        let cancellable = vm.objectWillChange.sink { _ in
            notifyCount += 1
        }
        defer { cancellable.cancel() }

        store.uiTheme = .darkroomFocus
        XCTAssertEqual(notifyCount, 1)

        store.uiTheme = .warmPaper
        XCTAssertEqual(notifyCount, 2)

        let reloaded = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore()
        )
        XCTAssertEqual(reloaded.uiTheme, .warmPaper)
    }

    @MainActor
    func testShortcutHelpCatalogReflectsCustomBindingsAndProofreadPriority() throws {
        let suiteName = "com.labelplus.shortcut_help.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: "settings",
            secretStore: InMemorySecretStore(),
            persistDebounceInterval: 0
        )

        // Customize mode toggle and canvas page switch shortcuts
        XCTAssertTrue(store.updateShortcut(.modeToggle, to: KeyBinding(key: .character("m"), command: true, shift: true)).isEmpty)
        XCTAssertTrue(store.updateShortcut(.picPrevCanvas, to: KeyBinding(key: .character("a"))).isEmpty)
        XCTAssertTrue(store.updateShortcut(.picNextCanvas, to: KeyBinding(key: .character("d"))).isEmpty)

        let normalSections = ShortcutHelpCatalog.sections(settingsStore: store, isProofreadMode: false)
        XCTAssertEqual(normalSections.map(\.id), ["navigation", "canvas", "proofread"])
        XCTAssertFalse(normalSections[2].isHighlighted)

        let navItems = normalSections[0].items
        XCTAssertEqual(navItems.first(where: { $0.id == "mode_toggle" })?.keys, "⇧⌘M")
        XCTAssertTrue(navItems.first(where: { $0.id == "switch_page" })?.keys.hasPrefix("A / D") == true)

        // Proofread mode promotes & highlights the proofread section
        let proofreadSections = ShortcutHelpCatalog.sections(settingsStore: store, isProofreadMode: true)
        XCTAssertEqual(proofreadSections.map(\.id), ["proofread", "navigation", "canvas"])
        XCTAssertTrue(proofreadSections[0].isHighlighted)

        // English localization has zero raw keys
        store.appLanguage = .english
        let enSections = ShortcutHelpCatalog.sections(settingsStore: store, isProofreadMode: false)
        for section in enSections {
            XCTAssertFalse(section.title.hasPrefix("shortcut."))
            for item in section.items {
                XCTAssertFalse(item.description.hasPrefix("shortcut."))
                XCTAssertFalse(item.description.hasPrefix("menu."))
                XCTAssertFalse(item.keys.hasPrefix("shortcut."))
            }
        }
    }

    func testCanvasBlankStartHelperCapsRecentEntries() {
        let entries = (1...15).map { idx in
            RecentFileEntry(
                path: "/tmp/manga/ch\(idx)/translation.txt",
                lastPageIndex: 0,
                lastLabelIndex: -1,
                lastOpenedAt: TimeInterval(idx)
            )
        }
        let visible = CanvasBlankStartHelper.recentEntries(from: entries)
        XCTAssertEqual(visible.count, 10)
        XCTAssertEqual(visible.first?.path, "/tmp/manga/ch1/translation.txt")
        XCTAssertEqual(visible.last?.path, "/tmp/manga/ch10/translation.txt")

        let homeFile = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Projects/chapter1/ch1.txt")
        XCTAssertEqual(
            CanvasBlankStartHelper.abbreviatedParentDirectory(for: homeFile),
            "~/Projects/chapter1"
        )
    }
}
