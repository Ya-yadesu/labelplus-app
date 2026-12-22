import AppKit
import Combine
import Foundation
import LabelPlusEngine
import SwiftUI

// MARK: - Core Setting Enums & Value Types

enum DefaultSaveFormat: String, Codable, CaseIterable, Identifiable {
    case lpText = "lpText"
    case meoJson = "meoJson"

    var id: String { rawValue }

    var displayName: String {
        localizedName(for: .zhHans)
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .lpText: return L10n.t("enum.save_format.lp", language: language)
        case .meoJson: return L10n.t("enum.save_format.meo", language: language)
        }
    }

    var engineFormat: DocumentFormat {
        switch self {
        case .lpText: return .lpText
        case .meoJson: return .meoJson
        }
    }
}

enum NewPictureScaleStrategy: String, Codable, CaseIterable, Identifiable {
    case defaultScale = "default"
    case fullSize = "full"
    case fitWindow = "fit"
    case keepPrevious = "previous"

    var id: String { rawValue }

    var displayName: String {
        localizedName(for: .zhHans)
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .defaultScale: return L10n.t("enum.scale.default", language: language)
        case .fullSize: return L10n.t("enum.scale.full", language: language)
        case .fitWindow: return L10n.t("enum.scale.fit", language: language)
        case .keepPrevious: return L10n.t("enum.scale.previous", language: language)
        }
    }
}

enum LabelSelectedHighlightStyle: String, Codable, CaseIterable, Identifiable {
    case ripple = "ripple"
    case stroke = "stroke"
    case none = "none"

    var id: String { rawValue }

    var displayName: String {
        localizedName(for: .zhHans)
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .ripple: return L10n.t("enum.label_highlight.ripple", language: language)
        case .stroke: return L10n.t("enum.label_highlight.stroke", language: language)
        case .none: return L10n.t("enum.label_highlight.none", language: language)
        }
    }
}

struct PresetGroupItem: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var colorHex: String
    var createOnNew: Bool

    init(id: UUID = UUID(), name: String, colorHex: String, createOnNew: Bool = true) {
        self.id = id
        self.name = name
        self.colorHex = Self.normalizeHex(colorHex)
        self.createOnNew = createOnNew
    }

    static let defaultPalette: [String] = [
        "FF0000", "0000FF", "008000", "1E90FF", "FFD700", "FF00FF", "A0522D", "FF4500", "9400D3",
    ]

    static let defaultItems: [PresetGroupItem] = [
        PresetGroupItem(name: "框内", colorHex: "FF0000", createOnNew: true),
        PresetGroupItem(name: "框外", colorHex: "0000FF", createOnNew: true),
    ]

    static func normalizeHex(_ raw: String, fallbackIndex: Int = 0) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        let isValidHex = (cleaned.count == 6 || cleaned.count == 8)
            && cleaned.unicodeScalars.allSatisfy {
                ("0"..."9").contains($0) || ("A"..."F").contains($0)
            }
        if isValidHex {
            return String(cleaned.prefix(6))
        }
        return defaultPalette[abs(fallbackIndex) % defaultPalette.count]
    }

    static func isValidGroupName(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !trimmed.contains(where: { $0 == "|" || $0.isWhitespace })
    }
}

// MARK: - Codable Payload & Store

private struct PersistedSettingsPayload: Codable {
    var appLanguage: AppLanguage
    var uiTheme: AppUITheme
    var appAppearancePreference: DSAppAppearancePreference
    var canvasStageStyle: DSCanvasStageStyle
    var warmPaperEditorEnabled: Bool
    var listDensity: DSListDensity
    var labelListStyle: DSLabelListStyle
    var darkModeCanvasDimEnabled: Bool
    var darkModeCanvasDimOpacity: Double
    var autoCheckUpdate: Bool
    var lastUpdateNoticeTimestamp: TimeInterval
    var autoOpenLastFile: Bool
    var autoCheckBackup: Bool
    var checkFormatWhenSave: Bool
    var recentFiles: [RecentFileEntry]
    var selectedTranslationAPI: ScriptConversionAPI
    var defaultSaveFormat: DefaultSaveFormat
    var editorFontSize: Double
    var showStatsBar: Bool
    private enum LegacyQuickInputCodingKeys: String, CodingKey {
        case quickInputItems
    }

    private struct LegacyQuickInputPayload: Decodable {
        let text: String
    }

    var presetGroups: [PresetGroupItem]
    var ligatureRules: [LigatureRuleItem]
    var didMigrateStarLigature: Bool
    var shortcuts: [String: KeyBinding]
    var useExportNameTemplate: Bool
    var exportNameTemplate: String
    var inputModeDefaultViewMode: String
    var labelModeDefaultViewMode: String
    var newPictureScaleStrategy: NewPictureScaleStrategy
    var useWheelToScale: Bool
    var instantTranslate: Bool
    var autoCenterLabel: Bool
    var overscrollStageEnabled: Bool
    var classicCanvasAnchorX: Double
    var classicCanvasAnchorY: Double
    var focusCanvasAnchorX: Double
    var focusCanvasAnchorY: Double
    var preferredProofreadPresentation: ProofreadPresentation
    var focusAutoConfirmOnNext: Bool
    var labelRadius: Double
    var labelColorOpacity: Double
    var labelTextOpaque: Bool
    var labelSelectedStroke: Bool
    var labelSelectedHighlightStyle: LabelSelectedHighlightStyle

    init(
        appLanguage: AppLanguage = .system,
        uiTheme: AppUITheme = .nativeStudio,
        appAppearancePreference: DSAppAppearancePreference = .system,
        canvasStageStyle: DSCanvasStageStyle = .default,
        warmPaperEditorEnabled: Bool = false,
        listDensity: DSListDensity = .standard,
        labelListStyle: DSLabelListStyle = .sideBySide,
        darkModeCanvasDimEnabled: Bool = true,
        darkModeCanvasDimOpacity: Double = AppSettingsStore.defaultDarkModeCanvasDimOpacity,
        autoCheckUpdate: Bool = true,
        lastUpdateNoticeTimestamp: TimeInterval = 0,
        autoOpenLastFile: Bool = false,
        autoCheckBackup: Bool = true,
        checkFormatWhenSave: Bool = true,
        recentFiles: [RecentFileEntry] = [],
        selectedTranslationAPI: ScriptConversionAPI = .systemLocal,
        defaultSaveFormat: DefaultSaveFormat = .lpText,
        editorFontSize: Double = 16.0,
        showStatsBar: Bool = true,
        presetGroups: [PresetGroupItem] = PresetGroupItem.defaultItems,
        ligatureRules: [LigatureRuleItem] = LigatureRuleItem.defaultItems,
        didMigrateStarLigature: Bool = true,
        shortcuts: [String: KeyBinding] = Self.defaultShortcutsDict(),
        useExportNameTemplate: Bool = false,
        exportNameTemplate: String = ExportTemplateFormatter.defaultTemplate,
        inputModeDefaultViewMode: String = ViewMode.index.rawValue,
        labelModeDefaultViewMode: String = ViewMode.group.rawValue,
        newPictureScaleStrategy: NewPictureScaleStrategy = .defaultScale,
        useWheelToScale: Bool = false,
        instantTranslate: Bool = false,
        autoCenterLabel: Bool = true,
        overscrollStageEnabled: Bool = true,
        classicCanvasAnchorX: Double = CanvasViewportAnchor.center.x,
        classicCanvasAnchorY: Double = CanvasViewportAnchor.center.y,
        focusCanvasAnchorX: Double = CanvasViewportAnchor.center.x,
        focusCanvasAnchorY: Double = CanvasViewportAnchor.center.y,
        preferredProofreadPresentation: ProofreadPresentation = .classic,
        focusAutoConfirmOnNext: Bool = true,
        labelRadius: Double = 24.0,
        labelColorOpacity: Double = Double(0x80) / 255.0,
        labelTextOpaque: Bool = false,
        labelSelectedStroke: Bool = true,
        labelSelectedHighlightStyle: LabelSelectedHighlightStyle = .ripple
    ) {
        self.appLanguage = appLanguage
        self.uiTheme = uiTheme
        self.appAppearancePreference = appAppearancePreference
        self.canvasStageStyle = canvasStageStyle
        self.warmPaperEditorEnabled = warmPaperEditorEnabled
        self.listDensity = listDensity
        self.labelListStyle = labelListStyle
        self.darkModeCanvasDimEnabled = darkModeCanvasDimEnabled
        self.darkModeCanvasDimOpacity = darkModeCanvasDimOpacity.clamped(to: AppSettingsStore.darkModeCanvasDimOpacityRange)
        self.autoCheckUpdate = autoCheckUpdate
        self.lastUpdateNoticeTimestamp = lastUpdateNoticeTimestamp
        self.autoOpenLastFile = autoOpenLastFile
        self.autoCheckBackup = autoCheckBackup
        self.checkFormatWhenSave = checkFormatWhenSave
        self.recentFiles = recentFiles
        self.selectedTranslationAPI = selectedTranslationAPI
        self.defaultSaveFormat = defaultSaveFormat
        self.editorFontSize = editorFontSize
        self.showStatsBar = showStatsBar
        self.presetGroups = presetGroups
        self.ligatureRules = ligatureRules
        self.didMigrateStarLigature = didMigrateStarLigature
        self.shortcuts = shortcuts
        self.useExportNameTemplate = useExportNameTemplate
        self.exportNameTemplate = exportNameTemplate
        self.inputModeDefaultViewMode = inputModeDefaultViewMode
        self.labelModeDefaultViewMode = labelModeDefaultViewMode
        self.newPictureScaleStrategy = newPictureScaleStrategy
        self.useWheelToScale = useWheelToScale
        self.instantTranslate = instantTranslate
        self.autoCenterLabel = autoCenterLabel
        self.overscrollStageEnabled = overscrollStageEnabled
        self.classicCanvasAnchorX = classicCanvasAnchorX.clampedFinite(
            to: CanvasViewportAnchor.clampedRange,
            default: CanvasViewportAnchor.center.x
        )
        self.classicCanvasAnchorY = classicCanvasAnchorY.clampedFinite(
            to: CanvasViewportAnchor.clampedRange,
            default: CanvasViewportAnchor.center.y
        )
        self.focusCanvasAnchorX = focusCanvasAnchorX.clampedFinite(
            to: CanvasViewportAnchor.clampedRange,
            default: CanvasViewportAnchor.center.x
        )
        self.focusCanvasAnchorY = focusCanvasAnchorY.clampedFinite(
            to: CanvasViewportAnchor.clampedRange,
            default: CanvasViewportAnchor.center.y
        )
        self.preferredProofreadPresentation = preferredProofreadPresentation
        self.focusAutoConfirmOnNext = focusAutoConfirmOnNext
        self.labelRadius = labelRadius
        self.labelColorOpacity = labelColorOpacity
        self.labelTextOpaque = labelTextOpaque
        self.labelSelectedStroke = labelSelectedStroke
        self.labelSelectedHighlightStyle = labelSelectedHighlightStyle
    }

    static func defaultShortcutsDict() -> [String: KeyBinding] {
        Dictionary(
            uniqueKeysWithValues: ShortcutActionID.allCases.map { ($0.rawValue, $0.defaultBinding) }
        )
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PersistedSettingsPayload()
        self.appLanguage = try c.decodeIfPresent(AppLanguage.self, forKey: .appLanguage) ?? defaults.appLanguage
        self.uiTheme = try c.decodeIfPresent(AppUITheme.self, forKey: .uiTheme) ?? defaults.uiTheme
        self.appAppearancePreference = try c.decodeIfPresent(DSAppAppearancePreference.self, forKey: .appAppearancePreference)
            ?? defaults.appAppearancePreference
        // One-way migration from legacy `uiTheme` ONLY when `canvasStageStyle` is absent (§2.5).
        // Preserves `uiTheme` untouched for downgrade safety without two-way syncing.
        if let decodedStage = try c.decodeIfPresent(DSCanvasStageStyle.self, forKey: .canvasStageStyle) {
            self.canvasStageStyle = decodedStage
        } else {
            self.canvasStageStyle = DSCanvasStageStyle(migratingLegacyTheme: self.uiTheme)
        }
        self.warmPaperEditorEnabled = try c.decodeIfPresent(Bool.self, forKey: .warmPaperEditorEnabled)
            ?? defaults.warmPaperEditorEnabled
        self.listDensity = try c.decodeIfPresent(DSListDensity.self, forKey: .listDensity)
            ?? defaults.listDensity
        self.labelListStyle = try c.decodeIfPresent(DSLabelListStyle.self, forKey: .labelListStyle)
            ?? defaults.labelListStyle
        self.darkModeCanvasDimEnabled = try c.decodeIfPresent(Bool.self, forKey: .darkModeCanvasDimEnabled) ?? defaults.darkModeCanvasDimEnabled
        self.darkModeCanvasDimOpacity = (
            try c.decodeIfPresent(Double.self, forKey: .darkModeCanvasDimOpacity)
                ?? defaults.darkModeCanvasDimOpacity
        ).clamped(to: AppSettingsStore.darkModeCanvasDimOpacityRange)
        self.autoCheckUpdate = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdate) ?? defaults.autoCheckUpdate
        self.lastUpdateNoticeTimestamp = try c.decodeIfPresent(TimeInterval.self, forKey: .lastUpdateNoticeTimestamp) ?? defaults.lastUpdateNoticeTimestamp
        self.autoOpenLastFile = try c.decodeIfPresent(Bool.self, forKey: .autoOpenLastFile) ?? defaults.autoOpenLastFile
        self.autoCheckBackup = try c.decodeIfPresent(Bool.self, forKey: .autoCheckBackup) ?? defaults.autoCheckBackup
        self.checkFormatWhenSave = try c.decodeIfPresent(Bool.self, forKey: .checkFormatWhenSave) ?? defaults.checkFormatWhenSave
        self.recentFiles = try c.decodeIfPresent([RecentFileEntry].self, forKey: .recentFiles) ?? defaults.recentFiles
        self.selectedTranslationAPI = try c.decodeIfPresent(ScriptConversionAPI.self, forKey: .selectedTranslationAPI) ?? defaults.selectedTranslationAPI
        self.defaultSaveFormat = try c.decodeIfPresent(DefaultSaveFormat.self, forKey: .defaultSaveFormat) ?? defaults.defaultSaveFormat
        self.editorFontSize = (try c.decodeIfPresent(Double.self, forKey: .editorFontSize) ?? defaults.editorFontSize).clamped(to: 12.0...48.0)
        self.showStatsBar = try c.decodeIfPresent(Bool.self, forKey: .showStatsBar) ?? defaults.showStatsBar
        self.presetGroups = try c.decodeIfPresent([PresetGroupItem].self, forKey: .presetGroups) ?? defaults.presetGroups
        var decodedRules = try c.decodeIfPresent([LigatureRuleItem].self, forKey: .ligatureRules) ?? defaults.ligatureRules
        // One-way lossless migration from legacy separate `quickInputItems` table into unified `ligatureRules`
        let legacyContainer = try decoder.container(keyedBy: LegacyQuickInputCodingKeys.self)
        if let legacyQuickItems = try legacyContainer.decodeIfPresent([LegacyQuickInputPayload].self, forKey: .quickInputItems) {
            let legacyQuickSet = Set(legacyQuickItems.map(\.text).filter { !$0.isEmpty })
            for idx in decodedRules.indices {
                decodedRules[idx].showInQuickInput = legacyQuickSet.contains(decodedRules[idx].replacement)
            }
            var existingReplacements = Set(decodedRules.map(\.replacement))
            for item in legacyQuickItems where !item.text.isEmpty && existingReplacements.insert(item.text).inserted {
                decodedRules.append(
                    LigatureRuleItem(trigger: "", replacement: item.text, showInQuickInput: true)
                )
            }
        }
        // One-time migration for legacy default `\star` (`⭐` -> `☆`) and orphan quick-input `("", "⭐")`.
        let alreadyMigratedStar = try c.decodeIfPresent(Bool.self, forKey: .didMigrateStarLigature) ?? false
        if !alreadyMigratedStar {
            for idx in decodedRules.indices where decodedRules[idx].trigger == "star" && decodedRules[idx].replacement == "⭐" {
                decodedRules[idx].replacement = "☆"
            }
            let hasHollowStar = decodedRules.contains(where: { $0.replacement == "☆" })
            decodedRules.removeAll(where: { $0.trigger.isEmpty && $0.replacement == "⭐" && hasHollowStar })
            if !hasHollowStar {
                for idx in decodedRules.indices where decodedRules[idx].trigger.isEmpty && decodedRules[idx].replacement == "⭐" {
                    decodedRules[idx].replacement = "☆"
                }
            }
        }
        self.ligatureRules = decodedRules
        self.didMigrateStarLigature = true
        self.shortcuts = try c.decodeIfPresent([String: KeyBinding].self, forKey: .shortcuts) ?? defaults.shortcuts
        self.useExportNameTemplate = try c.decodeIfPresent(Bool.self, forKey: .useExportNameTemplate) ?? defaults.useExportNameTemplate
        self.exportNameTemplate = ExportTemplateFormatter.sanitizeTemplate(
            try c.decodeIfPresent(String.self, forKey: .exportNameTemplate) ?? defaults.exportNameTemplate
        )
        self.inputModeDefaultViewMode = try c.decodeIfPresent(String.self, forKey: .inputModeDefaultViewMode) ?? defaults.inputModeDefaultViewMode
        self.labelModeDefaultViewMode = try c.decodeIfPresent(String.self, forKey: .labelModeDefaultViewMode) ?? defaults.labelModeDefaultViewMode
        self.newPictureScaleStrategy = try c.decodeIfPresent(NewPictureScaleStrategy.self, forKey: .newPictureScaleStrategy) ?? defaults.newPictureScaleStrategy
        self.useWheelToScale = try c.decodeIfPresent(Bool.self, forKey: .useWheelToScale) ?? defaults.useWheelToScale
        self.instantTranslate = try c.decodeIfPresent(Bool.self, forKey: .instantTranslate) ?? defaults.instantTranslate
        self.autoCenterLabel = try c.decodeIfPresent(Bool.self, forKey: .autoCenterLabel) ?? defaults.autoCenterLabel
        self.overscrollStageEnabled = try c.decodeIfPresent(Bool.self, forKey: .overscrollStageEnabled) ?? defaults.overscrollStageEnabled
        self.classicCanvasAnchorX = (try c.decodeIfPresent(Double.self, forKey: .classicCanvasAnchorX) ?? defaults.classicCanvasAnchorX)
            .clamped(to: CanvasViewportAnchor.clampedRange)
        self.classicCanvasAnchorY = (try c.decodeIfPresent(Double.self, forKey: .classicCanvasAnchorY) ?? defaults.classicCanvasAnchorY)
            .clamped(to: CanvasViewportAnchor.clampedRange)
        self.focusCanvasAnchorX = (try c.decodeIfPresent(Double.self, forKey: .focusCanvasAnchorX) ?? defaults.focusCanvasAnchorX)
            .clamped(to: CanvasViewportAnchor.clampedRange)
        self.focusCanvasAnchorY = (try c.decodeIfPresent(Double.self, forKey: .focusCanvasAnchorY) ?? defaults.focusCanvasAnchorY)
            .clamped(to: CanvasViewportAnchor.clampedRange)
        self.preferredProofreadPresentation = try c.decodeIfPresent(
            ProofreadPresentation.self,
            forKey: .preferredProofreadPresentation
        ) ?? defaults.preferredProofreadPresentation
        self.focusAutoConfirmOnNext = try c.decodeIfPresent(
            Bool.self,
            forKey: .focusAutoConfirmOnNext
        ) ?? defaults.focusAutoConfirmOnNext
        self.labelRadius = (try c.decodeIfPresent(Double.self, forKey: .labelRadius) ?? defaults.labelRadius).clamped(to: 8.0...48.0)
        self.labelColorOpacity = (try c.decodeIfPresent(Double.self, forKey: .labelColorOpacity) ?? defaults.labelColorOpacity).clamped(to: 0.05...1.0)
        self.labelTextOpaque = try c.decodeIfPresent(Bool.self, forKey: .labelTextOpaque) ?? defaults.labelTextOpaque
        let legacySelectedStroke = try c.decodeIfPresent(Bool.self, forKey: .labelSelectedStroke)
        if let decodedStyle = try c.decodeIfPresent(LabelSelectedHighlightStyle.self, forKey: .labelSelectedHighlightStyle) {
            self.labelSelectedHighlightStyle = decodedStyle
            self.labelSelectedStroke = legacySelectedStroke ?? (decodedStyle != .none)
        } else if let legacySelectedStroke {
            self.labelSelectedStroke = legacySelectedStroke
            self.labelSelectedHighlightStyle = legacySelectedStroke ? .ripple : .none
        } else {
            self.labelSelectedStroke = defaults.labelSelectedStroke
            self.labelSelectedHighlightStyle = defaults.labelSelectedHighlightStyle
        }
    }
}

@MainActor
final class AppSettingsStore: ObservableObject {
    nonisolated static let defaultStorageKey = "com.labelplus.app.settings.v1"
    nonisolated static let maxRecentFilesCount = 20
    nonisolated static let darkModeCanvasDimOpacityRange: ClosedRange<Double> = 0.05...0.50
    nonisolated static let defaultDarkModeCanvasDimOpacity: Double = 0.15

    nonisolated static func effectiveCanvasDimOpacity(
        isDarkMode: Bool,
        isEnabled: Bool,
        intensity: Double
    ) -> Double {
        guard isDarkMode, isEnabled else { return 0.0 }
        return intensity.clamped(to: darkModeCanvasDimOpacityRange)
    }

    // General & Runtime Preferences
    @Published var appLanguage: AppLanguage {
        didSet {
            if !isInitializing {
                appLanguage.applyToAppleLanguages(userDefaults: userDefaults)
                persistIfReady()
            }
        }
    }
    @Published var uiTheme: AppUITheme { didSet { persistIfReady() } }
    @Published var appAppearancePreference: DSAppAppearancePreference { didSet { persistIfReady() } }
    @Published var canvasStageStyle: DSCanvasStageStyle { didSet { persistIfReady() } }
    @Published var warmPaperEditorEnabled: Bool { didSet { persistIfReady() } }
    @Published var listDensity: DSListDensity { didSet { persistIfReady() } }
    @Published var labelListStyle: DSLabelListStyle { didSet { persistIfReady() } }
    @Published var darkModeCanvasDimEnabled: Bool { didSet { persistIfReady() } }
    @Published var darkModeCanvasDimOpacity: Double {
        didSet {
            let clamped = darkModeCanvasDimOpacity.clamped(to: Self.darkModeCanvasDimOpacityRange)
            if clamped != darkModeCanvasDimOpacity {
                darkModeCanvasDimOpacity = clamped
                return
            }
            persistIfReady()
        }
    }
    @Published var autoCheckUpdate: Bool { didSet { persistIfReady() } }
    @Published var lastUpdateNoticeTimestamp: TimeInterval { didSet { persistIfReady() } }
    @Published var autoOpenLastFile: Bool { didSet { persistIfReady() } }
    @Published var autoCheckBackup: Bool { didSet { persistIfReady() } }
    @Published var checkFormatWhenSave: Bool { didSet { persistIfReady() } }
    @Published var defaultSaveFormat: DefaultSaveFormat { didSet { persistIfReady() } }
    @Published var editorFontSize: Double { didSet { persistIfReady() } }
    @Published var showStatsBar: Bool { didSet { persistIfReady() } }

    // Tab: Tool (Script Conversion)
    @Published var selectedTranslationAPI: ScriptConversionAPI { didSet { persistIfReady() } }

    // Tab: Group
    @Published var presetGroups: [PresetGroupItem] { didSet { persistIfReady() } }

    // Tab: Ligature & Quick Input (unified single table)
    @Published var ligatureRules: [LigatureRuleItem] { didSet { persistIfReady() } }

    /// Derived deduplicated phrases shown in the editor's right-click "Quick Input" menu.
    var quickInputPhrases: [String] {
        var seen = Set<String>()
        var phrases: [String] = []
        for rule in ligatureRules where rule.showInQuickInput {
            let text = rule.replacement
            guard !text.isEmpty, seen.insert(text).inserted else { continue }
            phrases.append(text)
        }
        return phrases
    }

    // Tab: Shortcuts
    @Published var shortcuts: [ShortcutActionID: KeyBinding] { didSet { persistIfReady() } }

    // Tab: Export
    @Published var useExportNameTemplate: Bool { didSet { persistIfReady() } }
    @Published var exportNameTemplate: String {
        didSet {
            let cleaned = ExportTemplateFormatter.sanitizeTemplate(exportNameTemplate)
            if cleaned != exportNameTemplate {
                exportNameTemplate = cleaned
                return
            }
            persistIfReady()
        }
    }

    // Tab: Mode
    @Published var inputModeDefaultViewMode: ViewMode { didSet { persistIfReady() } }
    @Published var labelModeDefaultViewMode: ViewMode { didSet { persistIfReady() } }
    @Published var newPictureScaleStrategy: NewPictureScaleStrategy { didSet { persistIfReady() } }
    @Published var useWheelToScale: Bool { didSet { persistIfReady() } }
    @Published var instantTranslate: Bool { didSet { persistIfReady() } }
    @Published var autoCenterLabel: Bool { didSet { persistIfReady() } }
    @Published var overscrollStageEnabled: Bool { didSet { persistIfReady() } }
    @Published var classicCanvasAnchor: CanvasViewportAnchor {
        didSet {
            let clamped = classicCanvasAnchor.clamped
            if clamped != classicCanvasAnchor {
                classicCanvasAnchor = clamped
                return
            }
            persistIfReady()
        }
    }
    @Published var focusCanvasAnchor: CanvasViewportAnchor {
        didSet {
            let clamped = focusCanvasAnchor.clamped
            if clamped != focusCanvasAnchor {
                focusCanvasAnchor = clamped
                return
            }
            persistIfReady()
        }
    }
    @Published var preferredProofreadPresentation: ProofreadPresentation { didSet { persistIfReady() } }
    @Published var focusAutoConfirmOnNext: Bool { didSet { persistIfReady() } }

    func resetClassicCanvasAnchor() {
        classicCanvasAnchor = .center
    }

    func resetFocusCanvasAnchor() {
        focusCanvasAnchor = .center
    }

    // Tab: Label Appearance
    @Published var labelRadius: Double { didSet { persistIfReady() } }
    @Published var labelColorOpacity: Double { didSet { persistIfReady() } }
    @Published var labelTextOpaque: Bool { didSet { persistIfReady() } }
    @Published var labelSelectedHighlightStyle: LabelSelectedHighlightStyle { didSet { persistIfReady() } }

    var labelSelectedStroke: Bool {
        get { labelSelectedHighlightStyle != .none }
        set { labelSelectedHighlightStyle = newValue ? .stroke : .none }
    }

    /// Isolated store for recent files, reading progress, and per-file path bindings.
    /// Mutations on `historyStore` never fire `AppSettingsStore.objectWillChange`.
    let historyStore: WorkspaceHistoryStore

    private let userDefaults: UserDefaults
    private let storageKey: String
    private let secretStore: SecretStoreProtocol
    private let persistDebounceInterval: TimeInterval
    private var isInitializing = true
    private var hasPendingSettingsPersist = false
    private var settingsPersistWorkItem: DispatchWorkItem?
    private var willTerminateObserver: NSObjectProtocol?
    private var didResignActiveObserver: NSObjectProtocol?

    private(set) var settingsDiskWriteCount: Int = 0

    var progressDiskWriteCount: Int {
        historyStore.progressDiskWriteCount
    }

    var recentFiles: [RecentFileEntry] {
        historyStore.recentFiles
    }

    init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = AppSettingsStore.defaultStorageKey,
        secretStore: SecretStoreProtocol = KeychainSecretStore(),
        persistDebounceInterval: TimeInterval = 0.25
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
        self.secretStore = secretStore
        self.persistDebounceInterval = max(0, persistDebounceInterval)

        let payload: PersistedSettingsPayload
        if let data = userDefaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(PersistedSettingsPayload.self, from: data) {
            payload = decoded
        } else {
            payload = PersistedSettingsPayload()
        }

        self.appLanguage = payload.appLanguage
        self.uiTheme = payload.uiTheme
        self.appAppearancePreference = payload.appAppearancePreference
        self.canvasStageStyle = payload.canvasStageStyle
        self.warmPaperEditorEnabled = payload.warmPaperEditorEnabled
        self.listDensity = payload.listDensity
        self.labelListStyle = payload.labelListStyle
        self.darkModeCanvasDimEnabled = payload.darkModeCanvasDimEnabled
        self.darkModeCanvasDimOpacity = payload.darkModeCanvasDimOpacity
        self.autoCheckUpdate = payload.autoCheckUpdate
        self.lastUpdateNoticeTimestamp = payload.lastUpdateNoticeTimestamp
        self.autoOpenLastFile = payload.autoOpenLastFile
        self.autoCheckBackup = payload.autoCheckBackup
        self.checkFormatWhenSave = payload.checkFormatWhenSave
        self.selectedTranslationAPI = payload.selectedTranslationAPI
        self.defaultSaveFormat = payload.defaultSaveFormat
        self.editorFontSize = payload.editorFontSize
        self.showStatsBar = payload.showStatsBar
        self.presetGroups = payload.presetGroups
        self.ligatureRules = payload.ligatureRules

        var normalizedShortcuts: [ShortcutActionID: KeyBinding] = [:]
        var loadedCustomActions: [ShortcutActionID] = []
        for action in ShortcutActionID.allCases {
            if let loaded = payload.shortcuts[action.rawValue],
               (!action.requiresGlobalMenuModifier || loaded.isSafeForGlobalMenu) {
                normalizedShortcuts[action] = loaded
                if loaded != action.defaultBinding {
                    loadedCustomActions.append(action)
                }
            } else {
                normalizedShortcuts[action] = action.defaultBinding
            }
        }
        // If legacy persisted bindings collide with newly introduced default/reserved bindings
        // (e.g. a user previously bound ⌃⌘S or ⌥⌘F), minimally evict ONLY the conflicting custom
        // entries so valid unrelated custom bindings and 2-key swaps are never destroyed.
        if !ShortcutConflictDetector.detectConflicts(in: normalizedShortcuts).isEmpty {
            normalizedShortcuts = Self.resolveConflictingCustomShortcuts(
                in: normalizedShortcuts,
                customActions: Set(loadedCustomActions)
            )
        }
        self.shortcuts = normalizedShortcuts

        self.useExportNameTemplate = payload.useExportNameTemplate
        self.exportNameTemplate = payload.exportNameTemplate
        self.inputModeDefaultViewMode = ViewMode(rawValue: payload.inputModeDefaultViewMode) ?? .index
        self.labelModeDefaultViewMode = ViewMode(rawValue: payload.labelModeDefaultViewMode) ?? .group
        self.newPictureScaleStrategy = payload.newPictureScaleStrategy
        self.useWheelToScale = payload.useWheelToScale
        self.instantTranslate = payload.instantTranslate
        self.autoCenterLabel = payload.autoCenterLabel
        self.overscrollStageEnabled = payload.overscrollStageEnabled
        self.classicCanvasAnchor = CanvasViewportAnchor(
            x: payload.classicCanvasAnchorX,
            y: payload.classicCanvasAnchorY
        ).clamped
        self.focusCanvasAnchor = CanvasViewportAnchor(
            x: payload.focusCanvasAnchorX,
            y: payload.focusCanvasAnchorY
        ).clamped
        self.preferredProofreadPresentation = payload.preferredProofreadPresentation
        self.focusAutoConfirmOnNext = payload.focusAutoConfirmOnNext
        self.labelRadius = payload.labelRadius
        self.labelColorOpacity = payload.labelColorOpacity
        self.labelTextOpaque = payload.labelTextOpaque
        self.labelSelectedHighlightStyle = payload.labelSelectedHighlightStyle

        self.historyStore = WorkspaceHistoryStore(
            userDefaults: userDefaults,
            storageKeyPrefix: storageKey,
            persistDebounceInterval: max(0, persistDebounceInterval),
            legacyRecentFiles: payload.recentFiles
        )

        self.isInitializing = false

        self.willTerminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushPendingPersistence()
            }
        }

        self.didResignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushPendingPersistence()
            }
        }
    }

    deinit {
        settingsPersistWorkItem?.cancel()
        if let willTerminateObserver {
            NotificationCenter.default.removeObserver(willTerminateObserver)
        }
        if let didResignActiveObserver {
            NotificationCenter.default.removeObserver(didResignActiveObserver)
        }
    }

    // MARK: - Keychain Credentials (Baidu Translate)

    func loadBaiduCredentials() -> (appId: String, secretKey: String) {
        let appId = secretStore.readSecret(account: SecretAccount.baiduAppId) ?? ""
        let key = secretStore.readSecret(account: SecretAccount.baiduSecretKey) ?? ""
        return (appId, key)
    }

    @discardableResult
    func saveBaiduCredentials(appId: String, secretKey: String) -> Bool {
        let ok1 = secretStore.saveSecret(appId, account: SecretAccount.baiduAppId)
        let ok2 = secretStore.saveSecret(secretKey, account: SecretAccount.baiduSecretKey)
        objectWillChange.send()
        return ok1 && ok2
    }

    func clearBaiduCredentials() {
        _ = secretStore.deleteSecret(account: SecretAccount.baiduAppId)
        _ = secretStore.deleteSecret(account: SecretAccount.baiduSecretKey)
        objectWillChange.send()
    }

    var hasBaiduCredentials: Bool {
        let creds = loadBaiduCredentials()
        return !creds.appId.isEmpty && !creds.secretKey.isEmpty
    }

    // MARK: - Recent Files & Path Bindings (Forwarded to WorkspaceHistoryStore; do not fire objectWillChange)

    func recordRecentFile(url: URL, pageIndex: Int = 0, labelIndex: Int = 0) {
        historyStore.recordRecentFile(url: url, pageIndex: pageIndex, labelIndex: labelIndex)
    }

    func updateRecentProgress(url: URL, pageIndex: Int, labelIndex: Int?) {
        historyStore.updateRecentProgress(url: url, pageIndex: pageIndex, labelIndex: labelIndex)
    }

    func recentProgress(for url: URL) -> (pageIndex: Int, labelIndex: Int)? {
        historyStore.recentProgress(for: url)
    }

    func removeRecentFile(path: String) {
        historyStore.removeRecentFile(path: path)
    }

    func clearRecentFiles() {
        historyStore.clearRecentFiles()
    }

    func recordProofreadCompanionLP(projectURL: URL, lpURL: URL) {
        historyStore.recordProofreadCompanionLP(projectURL: projectURL, lpURL: lpURL)
    }

    func savedProofreadCompanionLP(for projectURL: URL) -> URL? {
        historyStore.savedProofreadCompanionLP(for: projectURL)
    }

    func resolvedProofreadCompanionLP(for projectURL: URL) -> URL {
        historyStore.resolvedProofreadCompanionLP(for: projectURL)
    }

    func recordImagesDirectory(_ directoryURL: URL?, for fileURL: URL) {
        historyStore.recordImagesDirectory(directoryURL, for: fileURL)
    }

    func savedImagesDirectory(for fileURL: URL) -> URL? {
        historyStore.savedImagesDirectory(for: fileURL)
    }

    nonisolated static func defaultProofreadCompanionLP(for projectURL: URL) -> URL {
        WorkspaceHistoryStore.defaultProofreadCompanionLP(for: projectURL)
    }

    func t(_ key: String) -> String {
        L10n.t(key, language: appLanguage)
    }

    func f(_ key: String, _ args: CVarArg...) -> String {
        let template = L10n.t(key, language: appLanguage)
        return String(format: template, arguments: args)
    }

    // MARK: - Helpers

    func binding(for action: ShortcutActionID) -> KeyBinding {
        shortcuts[action] ?? action.defaultBinding
    }

    func updateShortcut(_ action: ShortcutActionID, to newBinding: KeyBinding) -> [String] {
        var candidate = shortcuts
        candidate[action] = newBinding
        let conflicts = ShortcutConflictDetector.detectConflicts(in: candidate, language: appLanguage)
        if conflicts.isEmpty {
            shortcuts = candidate
        }
        return conflicts
    }

    var customizedShortcutCount: Int {
        ShortcutActionID.allCases.reduce(0) { count, action in
            count + (binding(for: action) != action.defaultBinding ? 1 : 0)
        }
    }

    func resetShortcut(_ action: ShortcutActionID) {
        shortcuts[action] = action.defaultBinding
    }

    func resetAllShortcuts() {
        var defaults: [ShortcutActionID: KeyBinding] = [:]
        for action in ShortcutActionID.allCases {
            defaults[action] = action.defaultBinding
        }
        shortcuts = defaults
    }

    /// Validated non-duplicate presets marked with `createOnNew == true` for new documents.
    var engineCreationPresets: [CategoryPreset] {
        var seen = Set<String>()
        var result: [CategoryPreset] = []
        for (idx, item) in presetGroups.enumerated() where item.createOnNew {
            let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard PresetGroupItem.isValidGroupName(trimmed), !seen.contains(trimmed) else {
                continue
            }
            seen.insert(trimmed)
            result.append(
                CategoryPreset(
                    name: trimmed,
                    colorHex: PresetGroupItem.normalizeHex(item.colorHex, fallbackIndex: idx)
                )
            )
        }
        return result
    }

    /// All valid preset group colors for matching when opening colorless LP `.txt` files.
    var engineColorMatchingPresets: [CategoryPreset] {
        var seen = Set<String>()
        var result: [CategoryPreset] = []
        for (idx, item) in presetGroups.enumerated() {
            let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard PresetGroupItem.isValidGroupName(trimmed), !seen.contains(trimmed) else {
                continue
            }
            seen.insert(trimmed)
            result.append(
                CategoryPreset(
                    name: trimmed,
                    colorHex: PresetGroupItem.normalizeHex(item.colorHex, fallbackIndex: idx)
                )
            )
        }
        return result
    }

    func adjustEditorFontSize(delta: Double) {
        editorFontSize = (editorFontSize + delta).clamped(to: 12.0...48.0)
    }

    /// Immediately flushes any debounced settings or reading-progress writes to `UserDefaults`.
    func flushPendingPersistence() {
        settingsPersistWorkItem?.cancel()
        settingsPersistWorkItem = nil
        if hasPendingSettingsPersist {
            writeSettingsNow()
        }

        historyStore.flushPendingPersistence()
    }

    private func persistIfReady() {
        guard !isInitializing else { return }
        hasPendingSettingsPersist = true
        guard persistDebounceInterval > 0 else {
            writeSettingsNow()
            return
        }
        settingsPersistWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.writeSettingsNow()
            }
        }
        settingsPersistWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + persistDebounceInterval, execute: workItem)
    }

    private func writeSettingsNow() {
        hasPendingSettingsPersist = false
        settingsPersistWorkItem = nil

        let rawShortcuts = Dictionary(
            uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) }
        )
        let payload = PersistedSettingsPayload(
            appLanguage: appLanguage,
            uiTheme: uiTheme,
            appAppearancePreference: appAppearancePreference,
            canvasStageStyle: canvasStageStyle,
            warmPaperEditorEnabled: warmPaperEditorEnabled,
            listDensity: listDensity,
            labelListStyle: labelListStyle,
            darkModeCanvasDimEnabled: darkModeCanvasDimEnabled,
            darkModeCanvasDimOpacity: darkModeCanvasDimOpacity,
            autoCheckUpdate: autoCheckUpdate,
            lastUpdateNoticeTimestamp: lastUpdateNoticeTimestamp,
            autoOpenLastFile: autoOpenLastFile,
            autoCheckBackup: autoCheckBackup,
            checkFormatWhenSave: checkFormatWhenSave,
            recentFiles: [],
            selectedTranslationAPI: selectedTranslationAPI,
            defaultSaveFormat: defaultSaveFormat,
            editorFontSize: editorFontSize,
            showStatsBar: showStatsBar,
            presetGroups: presetGroups,
            ligatureRules: ligatureRules,
            didMigrateStarLigature: true,
            shortcuts: rawShortcuts,
            useExportNameTemplate: useExportNameTemplate,
            exportNameTemplate: exportNameTemplate,
            inputModeDefaultViewMode: inputModeDefaultViewMode.rawValue,
            labelModeDefaultViewMode: labelModeDefaultViewMode.rawValue,
            newPictureScaleStrategy: newPictureScaleStrategy,
            useWheelToScale: useWheelToScale,
            instantTranslate: instantTranslate,
            autoCenterLabel: autoCenterLabel,
            overscrollStageEnabled: overscrollStageEnabled,
            classicCanvasAnchorX: classicCanvasAnchor.x,
            classicCanvasAnchorY: classicCanvasAnchor.y,
            focusCanvasAnchorX: focusCanvasAnchor.x,
            focusCanvasAnchorY: focusCanvasAnchor.y,
            preferredProofreadPresentation: preferredProofreadPresentation,
            focusAutoConfirmOnNext: focusAutoConfirmOnNext,
            labelRadius: labelRadius,
            labelColorOpacity: labelColorOpacity,
            labelTextOpaque: labelTextOpaque,
            labelSelectedStroke: labelSelectedHighlightStyle != .none,
            labelSelectedHighlightStyle: labelSelectedHighlightStyle
        )
        if let encoded = try? JSONEncoder().encode(payload) {
            userDefaults.set(encoded, forKey: storageKey)
            settingsDiskWriteCount += 1
        }
    }

    /// Minimally resolves startup shortcut conflicts by reverting ONLY custom bindings involved in
    /// an actual conflict, preserving unrelated custom bindings and valid 2-key swaps (e.g. Q ↔ W).
    nonisolated static func resolveConflictingCustomShortcuts(
        in candidate: [ShortcutActionID: KeyBinding],
        customActions: Set<ShortcutActionID>
    ) -> [ShortcutActionID: KeyBinding] {
        var resolved = candidate
        let allActions = ShortcutActionID.allCases

        // Pass 1: Evict any custom action that violates a single-action rule (unsafe modifier,
        // bare digit, reserved ⌘1-8, or reserved system shortcut).
        for action in allActions where customActions.contains(action) {
            var singleCheck = Dictionary(uniqueKeysWithValues: allActions.map { ($0, $0.defaultBinding) })
            singleCheck[action] = resolved[action] ?? action.defaultBinding
            // Check only non-pairwise conflicts by testing against defaults excluding pairwise matches
            let binding = resolved[action] ?? action.defaultBinding
            let violatesUnary = (action.requiresGlobalMenuModifier && !binding.isSafeForGlobalMenu)
                || binding.isBareDigit
                || binding.isReservedQuickGroupCommandDigit
            if violatesUnary {
                resolved[action] = action.defaultBinding
                continue
            }
            // Also check reserved system shortcuts & modeToggle fallback collision by isolating action
            var isolated: [ShortcutActionID: KeyBinding] = [:]
            for other in allActions {
                if other == action {
                    isolated[other] = binding
                } else {
                    // Use non-colliding dummy only if needed; check if conflict exists solely with reserved
                    isolated[other] = other.defaultBinding
                }
            }
            let conflictsWithOnlyAction = ShortcutConflictDetector.detectConflicts(in: isolated)
            if !conflictsWithOnlyAction.isEmpty {
                // Only evict in Pass 1 if it wasn't simply colliding with another action's default that is swapped
                let collidesWithOtherDefault = allActions.contains { other in
                    other != action
                        && action.scope.overlaps(with: other.scope)
                        && other.defaultBinding == binding
                }
                if !collidesWithOtherDefault {
                    resolved[action] = action.defaultBinding
                }
            }
        }

        // Pass 2: Iteratively resolve remaining pairwise collisions (and modeToggle fallback collisions)
        // by reverting ONLY the colliding custom action(s), leaving valid unrelated swaps untouched.
        let maxIterations = allActions.count * 2
        for _ in 0..<maxIterations {
            if ShortcutConflictDetector.detectConflicts(in: resolved).isEmpty {
                return resolved
            }

            var evicted = false
            // Check modeToggle fallback (⇧⌘M) conflict
            let modeBinding = resolved[.modeToggle] ?? ShortcutActionID.modeToggle.defaultBinding
            if !modeBinding.isSafeForGlobalMenu {
                for action in allActions where action != .modeToggle {
                    if resolved[action] == ShortcutActionID.modeToggleFallbackBinding && customActions.contains(action) {
                        resolved[action] = action.defaultBinding
                        evicted = true
                        break
                    }
                }
                if evicted { continue }
            }

            // Check pairwise collisions between overlapping scopes
            outer: for i in allActions.indices {
                let left = allActions[i]
                let leftBinding = resolved[left] ?? left.defaultBinding
                for j in (i + 1)..<allActions.count {
                    let right = allActions[j]
                    guard left.scope.overlaps(with: right.scope) else { continue }
                    let rightBinding = resolved[right] ?? right.defaultBinding
                    guard leftBinding == rightBinding else { continue }

                    let leftIsCustom = customActions.contains(left) && leftBinding != left.defaultBinding
                    let rightIsCustom = customActions.contains(right) && rightBinding != right.defaultBinding
                    if leftIsCustom && !rightIsCustom {
                        resolved[left] = left.defaultBinding
                        evicted = true
                        break outer
                    } else if rightIsCustom && !leftIsCustom {
                        resolved[right] = right.defaultBinding
                        evicted = true
                        break outer
                    } else if rightIsCustom {
                        resolved[right] = right.defaultBinding
                        evicted = true
                        break outer
                    } else if leftIsCustom {
                        resolved[left] = left.defaultBinding
                        evicted = true
                        break outer
                    }
                }
            }

            if !evicted {
                break
            }
        }

        if ShortcutConflictDetector.detectConflicts(in: resolved).isEmpty {
            return resolved
        }
        return Dictionary(uniqueKeysWithValues: allActions.map { ($0, $0.defaultBinding) })
    }

}

private extension Comparable {
    func clamped(to limits: ClosedRange<Self>) -> Self {
        min(max(self, limits.lowerBound), limits.upperBound)
    }
}

private extension Double {
    func clampedFinite(to limits: ClosedRange<Double>, default fallback: Double) -> Double {
        let safe = isFinite ? self : fallback
        return min(max(safe, limits.lowerBound), limits.upperBound)
    }
}
