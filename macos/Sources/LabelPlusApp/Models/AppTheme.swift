import AppKit
import SwiftUI

/// Legacy persisted UI theme enum retained strictly for one-way migration to `DSCanvasStageStyle`
/// and safe downgrade compatibility (DESIGN_SYSTEM.md §2.5, §8).
enum AppUITheme: String, Codable, CaseIterable, Identifiable {
    case nativeStudio = "native_studio"
    case darkroomFocus = "darkroom_focus"
    case warmPaper = "warm_paper"

    var id: String { rawValue }

    var displayName: String {
        localizedName(for: .zhHans)
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .nativeStudio: return L10n.t("theme.native_studio.name", language: language)
        case .darkroomFocus: return L10n.t("theme.darkroom_focus.name", language: language)
        case .warmPaper: return L10n.t("theme.warm_paper.name", language: language)
        }
    }

    func localizedSubtitle(for language: AppLanguage) -> String {
        switch self {
        case .nativeStudio: return L10n.t("theme.native_studio.desc", language: language)
        case .darkroomFocus: return L10n.t("theme.darkroom_focus.desc", language: language)
        case .warmPaper: return L10n.t("theme.warm_paper.desc", language: language)
        }
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        if cleaned.count == 8 {
            let r = Double((value >> 24) & 0xFF) / 255.0
            let g = Double((value >> 16) & 0xFF) / 255.0
            let b = Double((value >> 8) & 0xFF) / 255.0
            let a = Double(value & 0xFF) / 255.0
            self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
        } else {
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            self.init(red: r, green: g, blue: b)
        }
    }

    func toHexString() -> String {
        let nsColor = NSColor(self).usingColorSpace(.sRGB) ?? NSColor.red
        let r = Int(round(nsColor.redComponent * 255))
        let g = Int(round(nsColor.greenComponent * 255))
        let b = Int(round(nsColor.blueComponent * 255))
        return String(format: "%02X%02X%02X", r, g, b)
    }
}
