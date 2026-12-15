import AppKit
import SwiftUI
import XCTest
@testable import LabelPlusApp

@MainActor
final class DesignSystemTests: XCTestCase {

    // MARK: - Category Badge Contrast Guarantees (§6.2)

    func testCategoryStyleGuaranteesReadableContrastForTrickyColors() {
        // Mandated edge-case verification colors from DESIGN_SYSTEM.md §6.2:
        // white, black, pale yellow, neon green, deep blue, and accent-matching blue.
        let testHexes = [
            "FFFFFF",
            "000000",
            "FFF59D",
            "39FF14",
            "0D1B4C",
            "007AFF",
            "FF3B30",
            "8E8E93",
        ]

        for hex in testHexes {
            for scheme in [ColorScheme.light, ColorScheme.dark] {
                for isSelected in [false, true] {
                    for increaseContrast in [false, true] {
                        let resolved = DS.CategoryStyle.resolve(
                            hex: hex,
                            colorScheme: scheme,
                            isSelected: isSelected,
                            increaseContrast: increaseContrast
                        )
                        let expectedMin = increaseContrast
                            ? DS.CategoryStyle.increasedContrastTargetRatio
                            : DS.CategoryStyle.minimumTextContrastRatio
                        XCTAssertGreaterThanOrEqual(
                            resolved.contrastRatio,
                            expectedMin,
                            "Contrast failed for #\(hex) scheme=\(scheme) selected=\(isSelected) highContrast=\(increaseContrast): got \(resolved.contrastRatio)"
                        )
                    }
                }
            }
        }
    }

    func testCategoryStyleInvalidHexFallsBackSafely() {
        let resolved = DS.CategoryStyle.resolve(
            hex: "not-a-color",
            colorScheme: .light,
            isSelected: false
        )
        XCTAssertGreaterThanOrEqual(resolved.contrastRatio, DS.CategoryStyle.minimumTextContrastRatio)
    }

    // MARK: - D1 One-Way Legacy Theme Migration (§2.5, §8)

    func testLegacyUIThemeMigratesOneWayWhenCanvasStageMissing() {
        let suiteName = "com.labelplus.test.ds.migration.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let cases: [(legacyRaw: String, expectedStage: DSCanvasStageStyle)] = [
            ("native_studio", .default),
            ("darkroom_focus", .darkroom),
            ("warm_paper", .warmPaper),
        ]

        for (index, item) in cases.enumerated() {
            let key = "settings.case.\(index)"
            let legacyJSON = """
            {
              "uiTheme": "\(item.legacyRaw)",
              "darkModeCanvasDimEnabled": false,
              "darkModeCanvasDimOpacity": 0.32
            }
            """
            defaults.set(legacyJSON.data(using: .utf8), forKey: key)

            let store = AppSettingsStore(
                userDefaults: defaults,
                storageKey: key,
                persistDebounceInterval: 0
            )

            XCTAssertEqual(store.canvasStageStyle, item.expectedStage)
            XCTAssertEqual(store.uiTheme.rawValue, item.legacyRaw, "Legacy uiTheme must remain preserved for downgrade safety")
            XCTAssertFalse(store.warmPaperEditorEnabled, "Warm paper editor must default to OFF (§2.5)")
            XCTAssertEqual(store.listDensity, .standard, "List density must default to standard (D2)")
            XCTAssertEqual(store.appAppearancePreference, .system, "App appearance must default to system")
            XCTAssertFalse(store.darkModeCanvasDimEnabled, "Existing dim toggle must not be reset")
            XCTAssertEqual(store.darkModeCanvasDimOpacity, 0.32, accuracy: 0.001, "Existing dim opacity must not be reset")
        }
    }

    func testExplicitCanvasStageStyleIsNotOverwrittenByLegacyUITheme() {
        let suiteName = "com.labelplus.test.ds.explicit.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let key = "settings.explicit"
        let json = """
        {
          "uiTheme": "darkroom_focus",
          "canvasStageStyle": "warm_paper",
          "warmPaperEditorEnabled": true,
          "listDensity": "compact",
          "appAppearancePreference": "dark"
        }
        """
        defaults.set(json.data(using: .utf8), forKey: key)

        let store = AppSettingsStore(
            userDefaults: defaults,
            storageKey: key,
            persistDebounceInterval: 0
        )

        XCTAssertEqual(store.canvasStageStyle, .warmPaper)
        XCTAssertTrue(store.warmPaperEditorEnabled)
        XCTAssertEqual(store.listDensity, .compact)
        XCTAssertEqual(store.appAppearancePreference, .dark)
        XCTAssertEqual(store.uiTheme, .darkroomFocus)

        // Changing canvasStageStyle must NOT two-way sync back into legacy uiTheme (§8)
        store.canvasStageStyle = .default
        store.flushPendingPersistence()
        XCTAssertEqual(store.uiTheme, .darkroomFocus)
    }

    // MARK: - Warm Paper Editor & Density Independence (§2.5, §3.3, D2)

    func testWarmPaperEditorOnlyAppliesWhenWarmPaperStageActive() {
        let warmOn = DSAppearance(
            colorScheme: .light,
            stageStyle: .warmPaper,
            warmPaperEditorEnabled: true
        )
        let warmOff = DSAppearance(
            colorScheme: .light,
            stageStyle: .warmPaper,
            warmPaperEditorEnabled: false
        )
        let leftWarmStage = DSAppearance(
            colorScheme: .light,
            stageStyle: .default,
            warmPaperEditorEnabled: true
        )

        XCTAssertNotEqual(warmOn.editorBackgroundNSColor, NSColor.textBackgroundColor)
        XCTAssertEqual(warmOff.editorBackgroundNSColor, NSColor.textBackgroundColor)
        XCTAssertEqual(leftWarmStage.editorBackgroundNSColor, NSColor.textBackgroundColor)
    }

    func testListDensityMetricsAndMotionReduceFlag() {
        XCTAssertEqual(DSListDensity.standard.rowMinHeight, 30)
        XCTAssertEqual(DSListDensity.standard.rowVerticalInset, 6)
        XCTAssertEqual(DSListDensity.standard.rowFontSize, 13)

        XCTAssertEqual(DSListDensity.compact.rowMinHeight, 26)
        XCTAssertEqual(DSListDensity.compact.rowVerticalInset, 4)
        XCTAssertEqual(DSListDensity.compact.rowFontSize, 12)

        // Reduce motion disables animations completely (§7.1, §7.3)
        XCTAssertNil(DS.Motion.fast(reduceMotion: true))
        XCTAssertNil(DS.Motion.standard(reduceMotion: true))
        XCTAssertNotNil(DS.Motion.fast(reduceMotion: false))
        XCTAssertNotNil(DS.Motion.standard(reduceMotion: false))

        // Content typography stays independent of list density (§3.3)
        XCTAssertEqual(DS.ContentTypography.editorLineSpacing(for: 16.0), 4.0)
        XCTAssertEqual(DS.ContentTypography.editorLineSpacing(for: 24.0), 6.0)
    }

    // MARK: - Proportional Split Layout & Animation Math

    func testOpeningLeftSidebarShrinksCanvasAndRightPanelProportionally() {
        let ratio = 0.35
        let closed = WorkspaceSplitMath.computeHorizontalLayout(
            totalWidth: 1240,
            sidebarProgress: 0,
            rightPanelProgress: 1,
            rightRatio: ratio
        )
        let opened = WorkspaceSplitMath.computeHorizontalLayout(
            totalWidth: 1240,
            sidebarProgress: 1,
            rightPanelProgress: 1,
            rightRatio: ratio
        )

        XCTAssertEqual(closed.sidebarWidth, 0, accuracy: 0.01)
        XCTAssertEqual(opened.sidebarWidth, DS.Metrics.sidebarIdealWidth, accuracy: 0.01)

        // Both canvas and right panel narrow smoothly while preserving exact display ratio.
        XCTAssertLessThan(opened.canvasWidth, closed.canvasWidth)
        XCTAssertLessThan(opened.rightPanelWidth, closed.rightPanelWidth)

        let closedRightShare = closed.rightPanelWidth / (closed.canvasWidth + closed.rightPanelWidth)
        let openedRightShare = opened.rightPanelWidth / (opened.canvasWidth + opened.rightPanelWidth)
        XCTAssertEqual(closedRightShare, ratio, accuracy: 0.01)
        XCTAssertEqual(openedRightShare, ratio, accuracy: 0.01)
    }

    func testRestoringRightPanelAndResizingWindowPreservesRatioWithoutSnappingToMinimum() {
        let ratio = 0.40
        // Hidden state
        let hidden = WorkspaceSplitMath.computeHorizontalLayout(
            totalWidth: 1240,
            sidebarProgress: 0,
            rightPanelProgress: 0,
            rightRatio: ratio
        )
        XCTAssertEqual(hidden.rightPanelWidth, 0, accuracy: 0.01)
        XCTAssertEqual(hidden.canvasWidth, 1240, accuracy: 0.01)

        // Restored and window resized wider/narrower
        let restoredWide = WorkspaceSplitMath.computeHorizontalLayout(
            totalWidth: 1400,
            sidebarProgress: 0,
            rightPanelProgress: 1,
            rightRatio: ratio
        )
        XCTAssertEqual(restoredWide.rightPanelWidth, (1400 - 1) * CGFloat(ratio), accuracy: 1.0)
        XCTAssertGreaterThan(restoredWide.rightPanelWidth, DS.Metrics.rightPanelMinWidth + 200)
    }

    func testVerticalEditorCollapseAndExpandAnimatesSmoothlyToHeader() {
        let expanded = WorkspaceSplitMath.computeVerticalLayout(
            totalHeight: 700,
            editorHeaderHeight: 32,
            editorExpandProgress: 1,
            editorHeightRatio: 0.35
        )
        let midpoint = WorkspaceSplitMath.computeVerticalLayout(
            totalHeight: 700,
            editorHeaderHeight: 32,
            editorExpandProgress: 0.5,
            editorHeightRatio: 0.35
        )
        let collapsed = WorkspaceSplitMath.computeVerticalLayout(
            totalHeight: 700,
            editorHeaderHeight: 32,
            editorExpandProgress: 0,
            editorHeightRatio: 0.35
        )

        XCTAssertGreaterThan(expanded.editorBodyHeight, 150)
        XCTAssertEqual(midpoint.editorBodyHeight, expanded.editorBodyHeight * 0.5, accuracy: 0.5)
        XCTAssertEqual(collapsed.editorBodyHeight, 0, accuracy: 0.01)
        XCTAssertEqual(collapsed.editorTotalHeight, 32, accuracy: 0.01)
        XCTAssertEqual(collapsed.topHeight + collapsed.dividerHeight + collapsed.editorTotalHeight, 700, accuracy: 0.5)
    }
}
