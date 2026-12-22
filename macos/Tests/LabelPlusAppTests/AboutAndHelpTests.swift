import Foundation
@testable import LabelPlusApp
import XCTest

final class AboutAndHelpTests: XCTestCase {
    private func repoRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // LabelPlusAppTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // macos
            .deletingLastPathComponent() // labelplus-app
    }

    func testRepoAndBundledLicenseDocumentsAreSynchronizedMPL20() throws {
        let root = repoRootURL()
        let rootLicense = try String(contentsOf: root.appendingPathComponent("LICENSE"), encoding: .utf8)
        let rootThirdParty = try String(contentsOf: root.appendingPathComponent("THIRD_PARTY_LICENSES.md"), encoding: .utf8)
        let cargoToml = try String(contentsOf: root.appendingPathComponent("engine/Cargo.toml"), encoding: .utf8)

        XCTAssertTrue(rootLicense.contains("Mozilla Public License Version 2.0"))
        XCTAssertTrue(cargoToml.contains("license = \"MPL-2.0\""))
        XCTAssertTrue(rootThirdParty.contains("labelplus-sdk"))
        XCTAssertTrue(rootThirdParty.contains("BSD-2-Clause"))
        XCTAssertTrue(rootThirdParty.contains("Copyright (c) 2026, SHaRin"))
        XCTAssertTrue(rootThirdParty.contains("uniffi"))
        XCTAssertTrue(rootThirdParty.contains("MPL-2.0"))

        let bundledLicense = AppLegalCatalog.loadLicenseText()
        let bundledThirdParty = AppLegalCatalog.loadThirdPartyLicensesText()
        XCTAssertEqual(bundledLicense, rootLicense, "Bundled LICENSE.txt must match repo root LICENSE")
        XCTAssertEqual(bundledThirdParty, rootThirdParty, "Bundled THIRD_PARTY_LICENSES.md must match repo root THIRD_PARTY_LICENSES.md")
    }

    func testLegalCatalogURLsAndTrilingualRolesAreValid() {
        let urls = [
            AppLegalCatalog.repositoryURL,
            AppLegalCatalog.issuesURL,
            AppLegalCatalog.releasesURL,
            AppLegalCatalog.userGuideURL,
            AppLegalCatalog.licenseWebURL,
        ]
        for url in urls {
            XCTAssertEqual(url.scheme, "https", "Expected HTTPS URL: \(url)")
        }

        XCTAssertFalse(AppLegalCatalog.inspirationCredits.isEmpty)
        XCTAssertTrue(AppLegalCatalog.coreLibraryCredits.contains(where: { $0.id == "labelplus-sdk" && $0.licenseSPDX == "BSD-2-Clause" }))
        XCTAssertTrue(AppLegalCatalog.coreLibraryCredits.contains(where: { $0.id == "uniffi-rs" && $0.licenseSPDX == "MPL-2.0" }))

        for item in AppLegalCatalog.allCredits {
            XCTAssertEqual(item.repositoryURL.scheme, "https")
            XCTAssertFalse(item.author.isEmpty)
            XCTAssertFalse(item.licenseSPDX.isEmpty)
            for lang in [AppLanguage.zhHans, .zhHant, .english] {
                let role = item.localizedRole(for: lang)
                XCTAssertFalse(role.isEmpty)
                XCTAssertFalse(role.hasPrefix("about.credit."), "Missing localized credit role for \(item.id) in \(lang)")
            }
        }
    }

    func testHelpGuideCatalogCoversAllChaptersAcrossThreeLanguagesAndLiveShortcuts() {
        let customBindings: [ShortcutActionID: KeyBinding] = [
            .proofreadTogglePresentation: KeyBinding(key: .character("p"), command: true, option: true),
            .focusMirrorCard: KeyBinding(key: .character("k"), command: true, option: true),
        ]

        for lang in [AppLanguage.zhHans, .zhHant, .english] {
            let chapters = HelpGuideCatalog.chapters(language: lang, bindings: customBindings)
            XCTAssertEqual(chapters.map(\.id), HelpChapterID.allCases)
            for chapter in chapters {
                XCTAssertFalse(chapter.title.isEmpty)
                XCTAssertFalse(chapter.summary.isEmpty)
                XCTAssertFalse(chapter.sections.isEmpty)
            }

            let shortcutsChapter = chapters.first(where: { $0.id == .shortcuts })
            let allKeys = shortcutsChapter?.sections.flatMap(\.shortcutRows).map(\.keys).joined(separator: " ") ?? ""
            XCTAssertTrue(allKeys.contains("⌥⌘P"), "Custom Focus toggle binding should appear live in \(lang)")
            XCTAssertTrue(allKeys.contains("⌥⌘K"), "Custom Mirror Card binding should appear live in \(lang)")
        }

        // Search filtering
        let focusHitsZh = HelpGuideCatalog.filteredChapters(query: "沉浸", language: .zhHans)
        XCTAssertTrue(focusHitsZh.contains(where: { $0.id == .focus }))

        let focusHitsEn = HelpGuideCatalog.filteredChapters(query: "Reconciliation", language: .english)
        XCTAssertTrue(focusHitsEn.contains(where: { $0.id == .proofread }))

        let noHits = HelpGuideCatalog.filteredChapters(query: "zzzz-nonexistent-query-999", language: .english)
        XCTAssertTrue(noHits.isEmpty)
    }
}
