import Foundation
import LabelPlusEngine
import XCTest
@testable import LabelPlusApp

final class VersioningTests: XCTestCase {
    private var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // LabelPlusAppTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // macos
            .deletingLastPathComponent() // repo root
    }

    func testSingleSourceOfTruthConsistencyAcrossRepoFiles() throws {
        let versionRaw = try String(
            contentsOf: repoRootURL.appendingPathComponent("VERSION"),
            encoding: .utf8
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        let parsed = try XCTUnwrap(AppSemanticVersion(parsing: versionRaw))
        XCTAssertEqual(parsed.description, versionRaw)

        // Rust engine crate version matches VERSION
        XCTAssertEqual(engineVersion(), versionRaw)

        // Swift UpdateChecker fallback constant matches VERSION
        XCTAssertEqual(UpdateCheckerService.currentAppVersionString, versionRaw)

        // Info.plist CFBundleShortVersionString matches VERSION & CFBundleVersion is a positive integer
        let plistURL = repoRootURL
            .appendingPathComponent("macos/Sources/LabelPlusApp/Info.plist")
        let plistData = try Data(contentsOf: plistURL)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        )
        XCTAssertEqual(plist["CFBundleShortVersionString"] as? String, versionRaw)
        let buildString = try XCTUnwrap(plist["CFBundleVersion"] as? String)
        let buildInt = try XCTUnwrap(Int(buildString))
        XCTAssertGreaterThan(buildInt, 0)
    }

    func testSemVerPrereleaseParsingAndPrecedence() throws {
        let orderedRaw = [
            "1.0.0",
            "2.0.0-alpha",
            "2.0.0-alpha.1",
            "2.0.0-alpha.beta",
            "2.0.0-beta",
            "2.0.0-beta.1",
            "2.0.0-beta.2",
            "2.0.0-beta.10",
            "2.0.0-rc.1",
            "2.0.0",
            "2.0.1",
            "2.1.0-beta.1",
            "2.1.0",
        ]
        let versions = try orderedRaw.map { try XCTUnwrap(AppSemanticVersion(parsing: $0)) }
        for i in 0..<(versions.count - 1) {
            XCTAssertLessThan(
                versions[i],
                versions[i + 1],
                "Expected \(versions[i]) < \(versions[i + 1])"
            )
            XCTAssertFalse(versions[i + 1] < versions[i])
        }

        // Prefix v/V and build metadata (+...) are handled per SemVer 2.0.0
        let withVAndMeta = try XCTUnwrap(AppSemanticVersion(parsing: "v2.0.0-beta.1+20261222.105"))
        let plain = try XCTUnwrap(AppSemanticVersion(parsing: "2.0.0-beta.1"))
        XCTAssertEqual(withVAndMeta, plain)
        XCTAssertEqual(withVAndMeta.description, "2.0.0-beta.1")
        XCTAssertTrue(plain.isPrerelease)

        let stable = try XCTUnwrap(AppSemanticVersion(parsing: "2.0.0"))
        XCTAssertFalse(stable.isPrerelease)
        XCTAssertLessThan(plain, stable)

        // Numeric pre-release identifier has lower precedence than non-numeric (SemVer §11.4.3)
        let numPre = try XCTUnwrap(AppSemanticVersion(parsing: "2.0.0-1"))
        let alphaPre = try XCTUnwrap(AppSemanticVersion(parsing: "2.0.0-alpha"))
        XCTAssertLessThan(numPre, alphaPre)

        // Invalid inputs return nil
        XCTAssertNil(AppSemanticVersion(parsing: ""))
        XCTAssertNil(AppSemanticVersion(parsing: "v"))
        XCTAssertNil(AppSemanticVersion(parsing: "2.0.0-"))
        XCTAssertNil(AppSemanticVersion(parsing: "2.0.0-beta..1"))
        XCTAssertNil(AppSemanticVersion(parsing: "2.0.0+"))
        XCTAssertNil(AppSemanticVersion(parsing: "2.x.0"))
        XCTAssertNil(AppSemanticVersion(parsing: "1.2.3.4"))
    }

    func testUpdateCheckerChannelRoutingAndReleaseSelection() throws {
        let beta1 = try XCTUnwrap(AppSemanticVersion(parsing: "2.0.0-beta.1"))
        let stable1 = try XCTUnwrap(AppSemanticVersion(parsing: "1.0.0"))

        XCTAssertEqual(
            UpdateCheckerService.releaseAPIURL(for: beta1),
            UpdateCheckerService.defaultAllReleasesAPIURL
        )
        XCTAssertEqual(
            UpdateCheckerService.releaseAPIURL(for: stable1),
            UpdateCheckerService.defaultReleasesAPIURL
        )

        let releasesPayload = """
        [
          {
            "tag_name": "v2.0.0-beta.3",
            "html_url": "https://github.com/Ya-yadesu/labelplus-app/releases/tag/v2.0.0-beta.3",
            "body": "Draft build",
            "draft": true,
            "prerelease": true
          },
          {
            "tag_name": "v2.0.0-beta.2",
            "html_url": "https://github.com/Ya-yadesu/labelplus-app/releases/tag/v2.0.0-beta.2",
            "body": "Second beta",
            "draft": false,
            "prerelease": true
          },
          {
            "tag_name": "v1.0.0",
            "html_url": "https://github.com/Ya-yadesu/labelplus-app/releases/tag/v1.0.0",
            "body": "Initial baseline",
            "draft": false,
            "prerelease": false
          }
        ]
        """

        // Pre-release client receives v2.0.0-beta.2 and ignores draft v2.0.0-beta.3
        let betaResult = try UpdateCheckerService.parseReleaseResponse(
            data: Data(releasesPayload.utf8),
            currentVersion: beta1
        )
        XCTAssertTrue(betaResult.hasUpdate)
        XCTAssertEqual(betaResult.latestVersion.description, "2.0.0-beta.2")
        XCTAssertEqual(betaResult.releaseNotes, "Second beta")

        // Stable client ignores pre-releases and only compares against stable releases
        let stableResult = try UpdateCheckerService.parseReleaseResponse(
            data: Data(releasesPayload.utf8),
            currentVersion: stable1
        )
        XCTAssertFalse(stableResult.hasUpdate)
        XCTAssertEqual(stableResult.latestVersion.description, "1.0.0")

        // Pre-release client upgrades seamlessly to final 2.0.0 release
        let finalPayload = """
        [
          {
            "tag_name": "v2.0.0-beta.2",
            "html_url": "https://github.com/Ya-yadesu/labelplus-app/releases/tag/v2.0.0-beta.2",
            "body": "Beta 2",
            "draft": false,
            "prerelease": true
          },
          {
            "tag_name": "v2.0.0",
            "html_url": "https://github.com/Ya-yadesu/labelplus-app/releases/tag/v2.0.0",
            "body": "Stable 2.0.0",
            "draft": false,
            "prerelease": false
          }
        ]
        """
        let upgradeResult = try UpdateCheckerService.parseReleaseResponse(
            data: Data(finalPayload.utf8),
            currentVersion: beta1
        )
        XCTAssertTrue(upgradeResult.hasUpdate)
        XCTAssertEqual(upgradeResult.latestVersion.description, "2.0.0")

        // Array with only drafts gracefully reports no update
        let onlyDraftsPayload = """
        [
          {
            "tag_name": "v2.0.0",
            "draft": true,
            "prerelease": false
          }
        ]
        """
        let draftOnlyResult = try UpdateCheckerService.parseReleaseResponse(
            data: Data(onlyDraftsPayload.utf8),
            currentVersion: beta1
        )
        XCTAssertFalse(draftOnlyResult.hasUpdate)
        XCTAssertEqual(draftOnlyResult.latestVersion, beta1)
    }
}
