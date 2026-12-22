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

        // engine/Cargo.lock labelplus-engine version matches VERSION
        let cargoLockText = try String(
            contentsOf: repoRootURL.appendingPathComponent("engine/Cargo.lock"),
            encoding: .utf8
        )
        XCTAssertTrue(
            cargoLockText.contains("[[package]]\nname = \"labelplus-engine\"\nversion = \"\(versionRaw)\""),
            "engine/Cargo.lock must record labelplus-engine version \(versionRaw)"
        )

        // Swift UpdateChecker fallback constant matches VERSION
        XCTAssertEqual(UpdateCheckerService.currentAppVersionString, versionRaw)

        // Test runner bundle (xctest) must NOT pollute UpdateCheckerService.currentVersion / currentBuildNumber
        XCTAssertEqual(UpdateCheckerService.currentVersion.description, versionRaw)
        XCTAssertNil(UpdateCheckerService.currentBuildNumber)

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

    func testSemVerStrictWeakOrderingBigNumbersLeadingZerosAndBuildMetadata() throws {
        // Leading zeros rejected in core and purely-numeric prerelease identifiers (SemVer 2.0.0 §2/§9)
        XCTAssertNil(AppSemanticVersion(parsing: "01.0.0"))
        XCTAssertNil(AppSemanticVersion(parsing: "1.02.0"))
        XCTAssertNil(AppSemanticVersion(parsing: "1.2.03"))
        XCTAssertNil(AppSemanticVersion(parsing: "2.0.0-01"))
        XCTAssertNil(AppSemanticVersion(parsing: "2.0.0-beta.01"))
        // Alphanumeric prerelease starting with 0 and numeric 0 are valid per SemVer §9
        XCTAssertNotNil(AppSemanticVersion(parsing: "2.0.0-0"))
        XCTAssertNotNil(AppSemanticVersion(parsing: "2.0.0-01a"))

        // Build metadata validation (SemVer 2.0.0 §10)
        XCTAssertNotNil(AppSemanticVersion(parsing: "2.0.0+001"))
        XCTAssertNotNil(AppSemanticVersion(parsing: "2.0.0-beta.1+exp.sha.5114f85"))
        XCTAssertNil(AppSemanticVersion(parsing: "2.0.0+bad..meta"))
        XCTAssertNil(AppSemanticVersion(parsing: "2.0.0+bad_char"))
        XCTAssertNil(AppSemanticVersion(parsing: "2.0.0+a+b"))
        XCTAssertNil(AppSemanticVersion(parsing: "2.0.0+meta."))

        // Arbitrary-length numeric prerelease identifiers beyond UInt64.max compare numerically without overflow
        let bigA = try XCTUnwrap(AppSemanticVersion(parsing: "2.0.0-9999999999999999999999999"))
        let bigB = try XCTUnwrap(AppSemanticVersion(parsing: "2.0.0-10000000000000000000000000"))
        XCTAssertLessThan(bigA, bigB)
        XCTAssertFalse(bigB < bigA)

        // Manual leading-zero numeric prerelease preserves strict weak ordering and continues to next identifier
        let manualA = AppSemanticVersion(major: 2, minor: 0, patch: 0, prerelease: ["01", "a"])
        let manualB = AppSemanticVersion(major: 2, minor: 0, patch: 0, prerelease: ["1", "b"])
        XCTAssertLessThan(manualA, manualB)
        XCTAssertFalse(manualB < manualA)
        let manualEq1 = AppSemanticVersion(major: 2, minor: 0, patch: 0, prerelease: ["01"])
        let manualEq2 = AppSemanticVersion(major: 2, minor: 0, patch: 0, prerelease: ["1"])
        XCTAssertFalse(manualEq1 < manualEq2)
        XCTAssertFalse(manualEq2 < manualEq1)
    }

    func testSingleObjectReleaseFilteringHTTPSValidationAndHTTPErrors() throws {
        let stable1 = try XCTUnwrap(AppSemanticVersion(parsing: "1.0.0"))
        let beta1 = try XCTUnwrap(AppSemanticVersion(parsing: "2.0.0-beta.1"))

        // Single-object draft is ignored for all channels
        let draftObject = """
        {
          "tag_name": "v2.0.0",
          "html_url": "https://github.com/Ya-yadesu/labelplus-app/releases/tag/v2.0.0",
          "body": "Draft",
          "draft": true,
          "prerelease": false
        }
        """
        let draftRes = try UpdateCheckerService.parseReleaseResponse(
            data: Data(draftObject.utf8),
            currentVersion: stable1
        )
        XCTAssertFalse(draftRes.hasUpdate)
        XCTAssertEqual(draftRes.latestVersion, stable1)

        // Single-object prerelease (flag or SemVer tag) is filtered out for stable clients
        let prereleaseObject = """
        {
          "tag_name": "v2.0.0-beta.2",
          "html_url": "https://github.com/Ya-yadesu/labelplus-app/releases/tag/v2.0.0-beta.2",
          "body": "Beta 2",
          "draft": false,
          "prerelease": false
        }
        """
        let stableFiltered = try UpdateCheckerService.parseReleaseResponse(
            data: Data(prereleaseObject.utf8),
            currentVersion: stable1
        )
        XCTAssertFalse(stableFiltered.hasUpdate)
        XCTAssertEqual(stableFiltered.latestVersion, stable1)

        let betaAllowed = try UpdateCheckerService.parseReleaseResponse(
            data: Data(prereleaseObject.utf8),
            currentVersion: beta1
        )
        XCTAssertTrue(betaAllowed.hasUpdate)
        XCTAssertEqual(betaAllowed.latestVersion.description, "2.0.0-beta.2")

        // Non-HTTPS html_url falls back to defaultReleasesWebURL
        let insecureURLObject = """
        {
          "tag_name": "v2.0.0",
          "html_url": "javascript:alert(1)",
          "body": "Notes",
          "draft": false,
          "prerelease": false
        }
        """
        let sanitized = try UpdateCheckerService.parseReleaseResponse(
            data: Data(insecureURLObject.utf8),
            currentVersion: stable1
        )
        XCTAssertTrue(sanitized.hasUpdate)
        XCTAssertEqual(sanitized.releaseURL, UpdateCheckerService.defaultReleasesWebURL)

        // HTTP 404 reports no update; 403/429 report rate limit; 500 throws error
        let notFound = try UpdateCheckerService.handleHTTPResponse(
            statusCode: 404,
            data: Data(),
            currentVersion: stable1
        )
        XCTAssertFalse(notFound.hasUpdate)

        for rateStatus in [403, 429] {
            XCTAssertThrowsError(
                try UpdateCheckerService.handleHTTPResponse(
                    statusCode: rateStatus,
                    data: Data(),
                    currentVersion: stable1
                )
            ) { error in
                XCTAssertTrue(error.localizedDescription.contains("频率超限"))
            }
        }

        XCTAssertThrowsError(
            try UpdateCheckerService.handleHTTPResponse(
                statusCode: 500,
                data: Data(),
                currentVersion: stable1
            )
        )
    }

    func testSyncVersionScriptValidationContracts() throws {
        let scriptPath = repoRootURL.appendingPathComponent("scripts/sync-version.sh").path

        func runScript(_ args: [String]) throws -> (status: Int32, stdout: String, stderr: String) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [scriptPath] + args
            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            try process.run()
            process.waitUntilExit()
            let stdout = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return (process.terminationStatus, stdout, stderr)
        }

        let checkRes = try runScript(["--check"])
        XCTAssertEqual(checkRes.status, 0, "sync-version.sh --check failed: \(checkRes.stderr)")

        // Reject --check combined with NEW_VERSION
        let checkWithVersion = try runScript(["--check", "2.0.0"])
        XCTAssertNotEqual(checkWithVersion.status, 0)

        // Reject conflicting mode flags
        let conflictingModes = try runScript(["--check", "--print-version"])
        XCTAssertNotEqual(conflictingModes.status, 0)

        // Reject --build-number with --check
        let checkWithBuild = try runScript(["--check", "--build-number", "42"])
        XCTAssertNotEqual(checkWithBuild.status, 0)

        // Reject double vV prefix as invalid SemVer
        let doublePrefix = try runScript(["--print-build", "--build-number", "0"])
        XCTAssertNotEqual(doublePrefix.status, 0)

        // Reject --bump combined with NEW_VERSION, --check, or invalid level
        XCTAssertNotEqual(try runScript(["--bump", "patch", "2.0.1"]).status, 0)
        XCTAssertNotEqual(try runScript(["--bump", "patch", "--check"]).status, 0)
        XCTAssertNotEqual(try runScript(["--bump", "invalid"]).status, 0)
        XCTAssertNotEqual(try runScript(["--bump"]).status, 0)
    }

    func testSyncVersionBumpAndReleaseTagGuardInIsolatedGitRepo() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory
            .appendingPathComponent("lp-version-script-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // Copy only the script + the 5 version-tracked files into an isolated temp git repo
        let filesToCopy = [
            "scripts/sync-version.sh",
            "VERSION",
            "engine/Cargo.toml",
            "engine/Cargo.lock",
            "macos/Sources/LabelPlusApp/Info.plist",
            "macos/Sources/LabelPlusApp/Services/UpdateCheckerService.swift",
        ]
        for rel in filesToCopy {
            let src = repoRootURL.appendingPathComponent(rel)
            let dst = tempRoot.appendingPathComponent(rel)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: src, to: dst)
        }

        @discardableResult
        func run(_ exe: String, _ args: [String], cwd: URL = tempRoot) throws -> (status: Int32, stdout: String, stderr: String) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            p.currentDirectoryURL = cwd
            let outPipe = Pipe()
            let errPipe = Pipe()
            p.standardOutput = outPipe
            p.standardError = errPipe
            try p.run()
            p.waitUntilExit()
            let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return (p.terminationStatus, out, err)
        }

        let script = tempRoot.appendingPathComponent("scripts/sync-version.sh").path
        XCTAssertEqual(try run("/usr/bin/git", ["init"]).status, 0)
        XCTAssertEqual(try run("/usr/bin/git", ["config", "user.email", "test@example.com"]).status, 0)
        XCTAssertEqual(try run("/usr/bin/git", ["config", "user.name", "Test"]).status, 0)

        // Start from prerelease 2.0.0-beta.1 -> --bump release -> 2.0.0
        XCTAssertEqual(try run("/bin/bash", [script, "2.0.0-beta.1", "--build-number", "10"]).status, 0)
        XCTAssertEqual(try run("/bin/bash", [script, "--bump", "release", "--build-number", "11"]).status, 0)
        XCTAssertEqual(try run("/bin/bash", [script, "--print-version"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines), "2.0.0")
        XCTAssertEqual(try run("/bin/bash", [script, "--check"]).status, 0)

        // --bump release fails when already stable
        XCTAssertNotEqual(try run("/bin/bash", [script, "--bump", "release", "--build-number", "12"]).status, 0)

        // Commit 2.0.0 and tag v2.0.0
        XCTAssertEqual(try run("/usr/bin/git", ["add", "."]).status, 0)
        XCTAssertEqual(try run("/usr/bin/git", ["commit", "-m", "release 2.0.0"]).status, 0)

        // Tag check passes before tag exists and when HEAD == v2.0.0
        XCTAssertEqual(try run("/bin/bash", [script, "--check-release-tag"]).status, 0)
        XCTAssertEqual(try run("/usr/bin/git", ["tag", "-a", "v2.0.0", "-m", "v2.0.0"]).status, 0)
        XCTAssertEqual(try run("/bin/bash", [script, "--check-release-tag"]).status, 0)

        // New commit without bumping VERSION triggers --check-release-tag guard!
        try "hello\n".write(to: tempRoot.appendingPathComponent("README.tmp"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try run("/usr/bin/git", ["add", "README.tmp"]).status, 0)
        XCTAssertEqual(try run("/usr/bin/git", ["commit", "-m", "post-release fix"]).status, 0)

        let blocked = try run("/bin/bash", [script, "--check-release-tag"])
        XCTAssertNotEqual(blocked.status, 0)
        XCTAssertTrue(blocked.stderr.contains("--bump patch"), "Guard error should hint --bump patch: \(blocked.stderr)")

        // --bump patch -> 2.0.1 -> tag guard passes again!
        XCTAssertEqual(try run("/bin/bash", [script, "--bump", "patch"]).status, 0)
        XCTAssertEqual(try run("/bin/bash", [script, "--print-version"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines), "2.0.1")
        XCTAssertEqual(try run("/bin/bash", [script, "--check"]).status, 0)
        XCTAssertEqual(try run("/bin/bash", [script, "--check-release-tag"]).status, 0)

        // --bump minor -> 2.1.0, --bump major -> 3.0.0
        XCTAssertEqual(try run("/bin/bash", [script, "--bump", "minor"]).status, 0)
        XCTAssertEqual(try run("/bin/bash", [script, "--print-version"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines), "2.1.0")
        XCTAssertEqual(try run("/bin/bash", [script, "--bump", "major"]).status, 0)
        XCTAssertEqual(try run("/bin/bash", [script, "--print-version"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines), "3.0.0")
        XCTAssertEqual(try run("/bin/bash", [script, "--check"]).status, 0)
    }
}
