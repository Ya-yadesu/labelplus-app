import Foundation

enum AboutWindowTab: String, CaseIterable, Identifiable {
    case overview
    case credits
    case license

    var id: String { rawValue }

    func localizedTitle(for language: AppLanguage) -> String {
        switch self {
        case .overview: return L10n.t("about.tab.overview", language: language)
        case .credits: return L10n.t("about.tab.credits", language: language)
        case .license: return L10n.t("about.tab.license", language: language)
        }
    }
}

@MainActor
final class AuxiliaryWindowState: ObservableObject {
    @Published var selectedAboutTab: AboutWindowTab = .overview
    @Published var selectedHelpChapterID: HelpChapterID = .overview
    @Published var helpSearchQuery: String = ""
}

struct OpenSourceCreditItem: Identifiable, Equatable {
    enum Category: String, CaseIterable {
        case inspiration
        case coreLibrary
    }

    let id: String
    let name: String
    let category: Category
    let licenseSPDX: String
    let author: String
    let roleKey: String
    let repositoryURL: URL

    func localizedRole(for language: AppLanguage) -> String {
        L10n.t(roleKey, language: language)
    }
}

enum AppLegalCatalog {
    static let appName = "LabelPlus"
    static let copyrightNotice = "Copyright © 2026 Ya-yadesu"
    static let licenseSPDX = "MPL-2.0"
    static let licenseFullName = "Mozilla Public License Version 2.0"

    static let repositoryURL = URL(string: "https://github.com/Ya-yadesu/labelplus-app")!
    static let issuesURL = URL(string: "https://github.com/Ya-yadesu/labelplus-app/issues")!
    static let releasesURL = URL(string: "https://github.com/Ya-yadesu/labelplus-app/releases")!
    static let userGuideURL = URL(string: "https://github.com/Ya-yadesu/labelplus-app/blob/main/docs/USER_GUIDE.md")!
    static let licenseWebURL = URL(string: "https://www.mozilla.org/en-US/MPL/2.0/")!

    static let inspirationCredits: [OpenSourceCreditItem] = [
        OpenSourceCreditItem(
            id: "labelplus-original",
            name: "LabelPlus",
            category: .inspiration,
            licenseSPDX: "Original Spec",
            author: "Noodlefighter",
            roleKey: "about.credit.labelplus_original",
            repositoryURL: URL(string: "https://noodlefighter.com/label_plus/")!
        ),
        OpenSourceCreditItem(
            id: "labelplus-fx",
            name: "LabelPlusFX",
            category: .inspiration,
            licenseSPDX: "AGPL-3.0",
            author: "Meodinger Wang",
            roleKey: "about.credit.labelplus_fx",
            repositoryURL: URL(string: "https://github.com/Meodinger/LabelPlusFX")!
        ),
        OpenSourceCreditItem(
            id: "labelplus-fx-new",
            name: "LabelPlusFX_New",
            category: .inspiration,
            licenseSPDX: "AGPL-3.0",
            author: "Lost-Swords",
            roleKey: "about.credit.labelplus_fx_new",
            repositoryURL: URL(string: "https://github.com/Lost-Swords/LabelPlusFX_New")!
        ),
        OpenSourceCreditItem(
            id: "fanhuaji",
            name: "繁化姬 (zhconvert.org)",
            category: .inspiration,
            licenseSPDX: "Web API",
            author: "zhconvert.org",
            roleKey: "about.credit.fanhuaji",
            repositoryURL: URL(string: "https://zhconvert.org")!
        ),
    ]

    static let coreLibraryCredits: [OpenSourceCreditItem] = [
        OpenSourceCreditItem(
            id: "labelplus-sdk",
            name: "labelplus-sdk",
            category: .coreLibrary,
            licenseSPDX: "BSD-2-Clause",
            author: "Copyright (c) 2026, SHaRin",
            roleKey: "about.credit.labelplus_sdk",
            repositoryURL: URL(string: "https://github.com/syriku/labelplus-sdk")!
        ),
        OpenSourceCreditItem(
            id: "uniffi-rs",
            name: "UniFFI (uniffi-rs)",
            category: .coreLibrary,
            licenseSPDX: "MPL-2.0",
            author: "Mozilla Corporation & contributors",
            roleKey: "about.credit.uniffi",
            repositoryURL: URL(string: "https://github.com/mozilla/uniffi-rs")!
        ),
        OpenSourceCreditItem(
            id: "serde",
            name: "Serde & serde_json",
            category: .coreLibrary,
            licenseSPDX: "MIT OR Apache-2.0",
            author: "Erick Tryzelaar, David Tolnay",
            roleKey: "about.credit.serde",
            repositoryURL: URL(string: "https://github.com/serde-rs/serde")!
        ),
        OpenSourceCreditItem(
            id: "indexmap",
            name: "indexmap",
            category: .coreLibrary,
            licenseSPDX: "Apache-2.0 OR MIT",
            author: "bluss, Josh Stone",
            roleKey: "about.credit.indexmap",
            repositoryURL: URL(string: "https://github.com/indexmap-rs/indexmap")!
        ),
        OpenSourceCreditItem(
            id: "regex",
            name: "regex",
            category: .coreLibrary,
            licenseSPDX: "MIT OR Apache-2.0",
            author: "The Rust Project Developers",
            roleKey: "about.credit.regex",
            repositoryURL: URL(string: "https://github.com/rust-lang/regex")!
        ),
        OpenSourceCreditItem(
            id: "unicode-segmentation",
            name: "unicode-segmentation",
            category: .coreLibrary,
            licenseSPDX: "MIT OR Apache-2.0",
            author: "The Rust Project Developers",
            roleKey: "about.credit.unicode_segmentation",
            repositoryURL: URL(string: "https://github.com/unicode-rs/unicode-segmentation")!
        ),
        OpenSourceCreditItem(
            id: "thiserror",
            name: "thiserror",
            category: .coreLibrary,
            licenseSPDX: "MIT OR Apache-2.0",
            author: "David Tolnay",
            roleKey: "about.credit.thiserror",
            repositoryURL: URL(string: "https://github.com/dtolnay/thiserror")!
        ),
        OpenSourceCreditItem(
            id: "windows-rs",
            name: "windows-rs (windows-core)",
            category: .coreLibrary,
            licenseSPDX: "MIT OR Apache-2.0",
            author: "Microsoft Corporation",
            roleKey: "about.credit.windows_rs",
            repositoryURL: URL(string: "https://github.com/microsoft/windows-rs")!
        ),
        OpenSourceCreditItem(
            id: "rust-std",
            name: "Rust Standard Library",
            category: .coreLibrary,
            licenseSPDX: "MIT OR Apache-2.0",
            author: "The Rust Project Developers",
            roleKey: "about.credit.rust_std",
            repositoryURL: URL(string: "https://github.com/rust-lang/rust")!
        ),
    ]

    static var allCredits: [OpenSourceCreditItem] {
        inspirationCredits + coreLibraryCredits
    }

    static func loadLicenseText() -> String {
        if let url = Bundle.module.url(forResource: "LICENSE", withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        return """
        Mozilla Public License Version 2.0 (MPL-2.0)

        \(copyrightNotice)

        Full license text: \(licenseWebURL.absoluteString)
        Repository: \(repositoryURL.absoluteString)
        """
    }

    static func loadThirdPartyLicensesText() -> String {
        if let url = Bundle.module.url(forResource: "THIRD_PARTY_LICENSES", withExtension: "md"),
           let text = try? String(contentsOf: url, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        return coreLibraryCredits
            .map { "\($0.name) (\($0.licenseSPDX)) — \($0.author)\n\($0.repositoryURL.absoluteString)" }
            .joined(separator: "\n\n")
    }
}
