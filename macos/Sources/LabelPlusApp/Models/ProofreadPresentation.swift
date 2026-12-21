import Foundation

/// Presentation mode for v2 proofread sessions, completely independent of document data.
/// Classic keeps the split-view proofread table + bottom editor; Focus displays a full-bleed
/// canvas with an anchored floating proofread card and overlay drawers.
enum ProofreadPresentation: String, Codable, CaseIterable, Identifiable {
    case classic
    case focus

    var id: String { rawValue }

    var toggled: ProofreadPresentation {
        self == .classic ? .focus : .classic
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .classic: return L10n.t("focus.presentation.classic", language: language)
        case .focus: return L10n.t("focus.presentation.focus", language: language)
        }
    }
}

/// Preferred horizontal side on which the Focus proofreading card docks relative to the canvas anchor.
enum FocusCardSide: String, Codable, CaseIterable, Equatable {
    case leading
    case trailing

    var mirrored: FocusCardSide {
        self == .trailing ? .leading : .trailing
    }
}
