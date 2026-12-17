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

struct RecentFileEntry: Identifiable, Codable, Equatable {
    var path: String
    var lastPageIndex: Int
    var lastLabelIndex: Int
    var lastOpenedAt: TimeInterval

    var id: String { path }

    var url: URL {
        URL(fileURLWithPath: path)
    }

    var displayName: String {
        url.lastPathComponent
    }
}

struct RecentFileProgress: Codable, Equatable {
    var lastPageIndex: Int
    var lastLabelIndex: Int
}

// MARK: - Codable Payload & Store

private struct PersistedSettingsPayload: Codable {
    var appLanguage: AppLanguage
    var uiTheme: AppUITheme
    var appAppearancePreference: DSAppAppearancePreference
    var canvasStageStyle: DSCanvasStageStyle
    var warmPaperEditorEnabled: Bool
    var listDensity: DSListDensity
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
    var presetGroups: [PresetGroupItem]
    var ligatureRules: [LigatureRuleItem]
    var quickInputItems: [QuickInputItem]
    var shortcuts: [String: KeyBinding]
    var useExportNameTemplate: Bool
    var exportNameTemplate: String
    var inputModeDefaultViewMode: String
    var labelModeDefaultViewMode: String
    var newPictureScaleStrategy: NewPictureScaleStrategy
    var useWheelToScale: Bool
    var instantTranslate: Bool
    var autoCenterLabel: Bool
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
        quickInputItems: [QuickInputItem] = QuickInputItem.defaultItems,
        shortcuts: [String: KeyBinding] = Self.defaultShortcutsDict(),
        useExportNameTemplate: Bool = false,
        exportNameTemplate: String = ExportTemplateFormatter.defaultTemplate,
        inputModeDefaultViewMode: String = ViewMode.index.rawValue,
        labelModeDefaultViewMode: String = ViewMode.group.rawValue,
        newPictureScaleStrategy: NewPictureScaleStrategy = .defaultScale,
        useWheelToScale: Bool = false,
        instantTranslate: Bool = false,
        autoCenterLabel: Bool = true,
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
        self.quickInputItems = quickInputItems
        self.shortcuts = shortcuts
        self.useExportNameTemplate = useExportNameTemplate
        self.exportNameTemplate = exportNameTemplate
        self.inputModeDefaultViewMode = inputModeDefaultViewMode
        self.labelModeDefaultViewMode = labelModeDefaultViewMode
        self.newPictureScaleStrategy = newPictureScaleStrategy
        self.useWheelToScale = useWheelToScale
        self.instantTranslate = instantTranslate
        self.autoCenterLabel = autoCenterLabel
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
        self.ligatureRules = try c.decodeIfPresent([LigatureRuleItem].self, forKey: .ligatureRules) ?? defaults.ligatureRules
        self.quickInputItems = try c.decodeIfPresent([QuickInputItem].self, forKey: .quickInputItems) ?? defaults.quickInputItems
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
    @Published var recentFiles: [RecentFileEntry] { didSet { persistIfReady() } }
    @Published var defaultSaveFormat: DefaultSaveFormat { didSet { persistIfReady() } }
    @Published var editorFontSize: Double { didSet { persistIfReady() } }
    @Published var showStatsBar: Bool { didSet { persistIfReady() } }

    // Tab: Tool (Script Conversion)
    @Published var selectedTranslationAPI: ScriptConversionAPI { didSet { persistIfReady() } }

    // Tab: Group
    @Published var presetGroups: [PresetGroupItem] { didSet { persistIfReady() } }

    // Tab: Ligature
    @Published var ligatureRules: [LigatureRuleItem] { didSet { persistIfReady() } }

    // Tab: Quick Input
    @Published var quickInputItems: [QuickInputItem] { didSet { persistIfReady() } }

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

    // Tab: Label Appearance
    @Published var labelRadius: Double { didSet { persistIfReady() } }
    @Published var labelColorOpacity: Double { didSet { persistIfReady() } }
    @Published var labelTextOpaque: Bool { didSet { persistIfReady() } }
    @Published var labelSelectedHighlightStyle: LabelSelectedHighlightStyle { didSet { persistIfReady() } }

    var labelSelectedStroke: Bool {
        get { labelSelectedHighlightStyle != .none }
        set { labelSelectedHighlightStyle = newValue ? .stroke : .none }
    }

    private let userDefaults: UserDefaults
    private let storageKey: String
    private let secretStore: SecretStoreProtocol
    private let persistDebounceInterval: TimeInterval
    private var isInitializing = true
    private var recentProgressByPath: [String: RecentFileProgress] = [:]
    private var proofreadCompanionLPByProjectPath: [String: String] = [:]
    private var imagesDirectoryByFilePath: [String: String] = [:]
    private var hasPendingSettingsPersist = false
    private var hasPendingProgressPersist = false
    private var settingsPersistWorkItem: DispatchWorkItem?
    private var progressPersistWorkItem: DispatchWorkItem?
    private var willTerminateObserver: NSObjectProtocol?
    private var didResignActiveObserver: NSObjectProtocol?

    private(set) var settingsDiskWriteCount: Int = 0
    private(set) var progressDiskWriteCount: Int = 0

    private var progressStorageKey: String {
        "\(storageKey).recentProgress"
    }

    private var proofreadCompanionStorageKey: String {
        "\(storageKey).proofreadCompanions"
    }

    private var imagesDirectoryStorageKey: String {
        "\(storageKey).imagesDirectories"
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
        self.darkModeCanvasDimEnabled = payload.darkModeCanvasDimEnabled
        self.darkModeCanvasDimOpacity = payload.darkModeCanvasDimOpacity
        self.autoCheckUpdate = payload.autoCheckUpdate
        self.lastUpdateNoticeTimestamp = payload.lastUpdateNoticeTimestamp
        self.autoOpenLastFile = payload.autoOpenLastFile
        self.autoCheckBackup = payload.autoCheckBackup
        self.checkFormatWhenSave = payload.checkFormatWhenSave
        self.recentFiles = payload.recentFiles
        self.selectedTranslationAPI = payload.selectedTranslationAPI
        self.defaultSaveFormat = payload.defaultSaveFormat
        self.editorFontSize = payload.editorFontSize
        self.showStatsBar = payload.showStatsBar
        self.presetGroups = payload.presetGroups
        self.ligatureRules = payload.ligatureRules
        self.quickInputItems = payload.quickInputItems

        var normalizedShortcuts: [ShortcutActionID: KeyBinding] = [:]
        for action in ShortcutActionID.allCases {
            if let loaded = payload.shortcuts[action.rawValue],
               (!action.requiresGlobalMenuModifier || loaded.isSafeForGlobalMenu) {
                normalizedShortcuts[action] = loaded
            } else {
                normalizedShortcuts[action] = action.defaultBinding
            }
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
        self.labelRadius = payload.labelRadius
        self.labelColorOpacity = payload.labelColorOpacity
        self.labelTextOpaque = payload.labelTextOpaque
        self.labelSelectedHighlightStyle = payload.labelSelectedHighlightStyle

        // Seed volatile per-file reading progress from payload, then overlay the dedicated
        // lightweight progress store so frequent label clicks never rewrite full settings.
        var progressMap: [String: RecentFileProgress] = [:]
        for entry in payload.recentFiles {
            progressMap[entry.path] = RecentFileProgress(
                lastPageIndex: entry.lastPageIndex,
                lastLabelIndex: entry.lastLabelIndex
            )
        }
        if let progressData = userDefaults.data(forKey: "\(storageKey).recentProgress"),
           let decodedProgress = try? JSONDecoder().decode([String: RecentFileProgress].self, from: progressData) {
            for (path, progress) in decodedProgress {
                progressMap[path] = progress
            }
        }
        self.recentProgressByPath = progressMap

        if let compData = userDefaults.data(forKey: "\(storageKey).proofreadCompanions"),
           let decodedComp = try? JSONDecoder().decode([String: String].self, from: compData) {
            self.proofreadCompanionLPByProjectPath = decodedComp
        }

        if let imgDirData = userDefaults.data(forKey: "\(storageKey).imagesDirectories"),
           let decodedImgDirs = try? JSONDecoder().decode([String: String].self, from: imgDirData) {
            self.imagesDirectoryByFilePath = decodedImgDirs
        }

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
        progressPersistWorkItem?.cancel()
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

    // MARK: - Recent Files & Work Progress

    func recordRecentFile(url: URL, pageIndex: Int = 0, labelIndex: Int = 0) {
        let path = url.standardizedFileURL.path
        let existingProgress = recentProgressByPath[path] ?? recentFiles.first(where: { $0.path == path }).map {
            RecentFileProgress(lastPageIndex: $0.lastPageIndex, lastLabelIndex: $0.lastLabelIndex)
        }
        let resolvedProgress = existingProgress ?? RecentFileProgress(
            lastPageIndex: pageIndex,
            lastLabelIndex: labelIndex
        )
        recentProgressByPath[path] = resolvedProgress

        recentFiles.removeAll { $0.path == path }
        let entry = RecentFileEntry(
            path: path,
            lastPageIndex: resolvedProgress.lastPageIndex,
            lastLabelIndex: resolvedProgress.lastLabelIndex,
            lastOpenedAt: Date().timeIntervalSince1970
        )
        recentFiles.insert(entry, at: 0)
        if recentFiles.count > Self.maxRecentFilesCount {
            recentFiles = Array(recentFiles.prefix(Self.maxRecentFilesCount))
        }
        let validPaths = Set(recentFiles.map(\.path))
        recentProgressByPath = recentProgressByPath.filter { validPaths.contains($0.key) }
        scheduleProgressPersist()
    }

    func updateRecentProgress(url: URL, pageIndex: Int, labelIndex: Int?) {
        let path = url.standardizedFileURL.path
        guard recentFiles.contains(where: { $0.path == path }) else { return }
        let next = RecentFileProgress(lastPageIndex: pageIndex, lastLabelIndex: labelIndex ?? -1)
        // Short-circuit when page & label haven't changed (avoids redundant disk writes & view invalidations).
        if recentProgressByPath[path] == next {
            return
        }
        recentProgressByPath[path] = next
        scheduleProgressPersist()
    }

    func recentProgress(for url: URL) -> (pageIndex: Int, labelIndex: Int)? {
        let path = url.standardizedFileURL.path
        guard recentFiles.contains(where: { $0.path == path }) else { return nil }
        if let progress = recentProgressByPath[path] {
            return (progress.lastPageIndex, progress.lastLabelIndex)
        }
        guard let entry = recentFiles.first(where: { $0.path == path }) else { return nil }
        return (entry.lastPageIndex, entry.lastLabelIndex)
    }

    func removeRecentFile(path: String) {
        recentFiles.removeAll { $0.path == path }
        if recentProgressByPath.removeValue(forKey: path) != nil {
            scheduleProgressPersist()
        }
    }

    func clearRecentFiles() {
        recentFiles.removeAll()
        if !recentProgressByPath.isEmpty {
            recentProgressByPath.removeAll()
            scheduleProgressPersist()
        }
    }

    // MARK: - Custom Proofread Companion LP Path Bindings

    func recordProofreadCompanionLP(projectURL: URL, lpURL: URL) {
        let key = projectURL.standardizedFileURL.path
        let val = lpURL.standardizedFileURL.path
        guard proofreadCompanionLPByProjectPath[key] != val else { return }
        proofreadCompanionLPByProjectPath[key] = val
        if let encoded = try? JSONEncoder().encode(proofreadCompanionLPByProjectPath) {
            userDefaults.set(encoded, forKey: proofreadCompanionStorageKey)
        }
    }

    func savedProofreadCompanionLP(for projectURL: URL) -> URL? {
        let key = projectURL.standardizedFileURL.path
        guard let raw = proofreadCompanionLPByProjectPath[key], !raw.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: raw)
    }

    func resolvedProofreadCompanionLP(for projectURL: URL) -> URL {
        if let custom = savedProofreadCompanionLP(for: projectURL) {
            return custom
        }
        return Self.defaultProofreadCompanionLP(for: projectURL)
    }

    // MARK: - Custom Images Directory Bindings

    func recordImagesDirectory(_ directoryURL: URL?, for fileURL: URL) {
        let key = fileURL.standardizedFileURL.path
        let defaultDirPath = fileURL.deletingLastPathComponent().standardizedFileURL.path
        let targetPath = directoryURL?.standardizedFileURL.path
        if let targetPath, !targetPath.isEmpty, targetPath != defaultDirPath {
            guard imagesDirectoryByFilePath[key] != targetPath else { return }
            imagesDirectoryByFilePath[key] = targetPath
        } else {
            guard imagesDirectoryByFilePath.removeValue(forKey: key) != nil else { return }
        }
        if let encoded = try? JSONEncoder().encode(imagesDirectoryByFilePath) {
            userDefaults.set(encoded, forKey: imagesDirectoryStorageKey)
        }
    }

    func savedImagesDirectory(for fileURL: URL) -> URL? {
        let key = fileURL.standardizedFileURL.path
        guard let raw = imagesDirectoryByFilePath[key], !raw.isEmpty else {
            return nil
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: raw, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        return URL(fileURLWithPath: raw, isDirectory: true)
    }

    nonisolated static func defaultProofreadCompanionLP(for projectURL: URL) -> URL {
        let name = projectURL.lastPathComponent
        let dir = projectURL.deletingLastPathComponent()
        if name.lowercased().hasSuffix(".proofread.json"), name.count > ".proofread.json".count {
            let stem = String(name.dropLast(".proofread.json".count))
            return dir.appendingPathComponent("\(stem).txt")
        }
        let stem = projectURL.deletingPathExtension().lastPathComponent
        return dir.appendingPathComponent("\(stem).txt")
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
        let conflicts = ShortcutConflictDetector.detectConflicts(in: candidate)
        if conflicts.isEmpty {
            shortcuts = candidate
        }
        return conflicts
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

        progressPersistWorkItem?.cancel()
        progressPersistWorkItem = nil
        if hasPendingProgressPersist {
            writeRecentProgressNow()
        }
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

    private func scheduleProgressPersist() {
        guard !isInitializing else { return }
        hasPendingProgressPersist = true
        guard persistDebounceInterval > 0 else {
            writeRecentProgressNow()
            return
        }
        progressPersistWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.writeRecentProgressNow()
            }
        }
        progressPersistWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + persistDebounceInterval, execute: workItem)
    }

    private func writeSettingsNow() {
        hasPendingSettingsPersist = false
        settingsPersistWorkItem = nil

        let rawShortcuts = Dictionary(
            uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) }
        )
        let syncedRecentFiles = recentFiles.map { entry -> RecentFileEntry in
            var copy = entry
            if let progress = recentProgressByPath[entry.path] {
                copy.lastPageIndex = progress.lastPageIndex
                copy.lastLabelIndex = progress.lastLabelIndex
            }
            return copy
        }
        let payload = PersistedSettingsPayload(
            appLanguage: appLanguage,
            uiTheme: uiTheme,
            appAppearancePreference: appAppearancePreference,
            canvasStageStyle: canvasStageStyle,
            warmPaperEditorEnabled: warmPaperEditorEnabled,
            listDensity: listDensity,
            darkModeCanvasDimEnabled: darkModeCanvasDimEnabled,
            darkModeCanvasDimOpacity: darkModeCanvasDimOpacity,
            autoCheckUpdate: autoCheckUpdate,
            lastUpdateNoticeTimestamp: lastUpdateNoticeTimestamp,
            autoOpenLastFile: autoOpenLastFile,
            autoCheckBackup: autoCheckBackup,
            checkFormatWhenSave: checkFormatWhenSave,
            recentFiles: syncedRecentFiles,
            selectedTranslationAPI: selectedTranslationAPI,
            defaultSaveFormat: defaultSaveFormat,
            editorFontSize: editorFontSize,
            showStatsBar: showStatsBar,
            presetGroups: presetGroups,
            ligatureRules: ligatureRules,
            quickInputItems: quickInputItems,
            shortcuts: rawShortcuts,
            useExportNameTemplate: useExportNameTemplate,
            exportNameTemplate: exportNameTemplate,
            inputModeDefaultViewMode: inputModeDefaultViewMode.rawValue,
            labelModeDefaultViewMode: labelModeDefaultViewMode.rawValue,
            newPictureScaleStrategy: newPictureScaleStrategy,
            useWheelToScale: useWheelToScale,
            instantTranslate: instantTranslate,
            autoCenterLabel: autoCenterLabel,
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

    private func writeRecentProgressNow() {
        hasPendingProgressPersist = false
        progressPersistWorkItem = nil

        if let encoded = try? JSONEncoder().encode(recentProgressByPath) {
            userDefaults.set(encoded, forKey: progressStorageKey)
            progressDiskWriteCount += 1
        }
    }
}

private extension Comparable {
    func clamped(to limits: ClosedRange<Self>) -> Self {
        min(max(self, limits.lowerBound), limits.upperBound)
    }
}
