import Foundation

struct AppSemanticVersion: Comparable, Equatable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]

    var isPrerelease: Bool {
        !prerelease.isEmpty
    }

    var description: String {
        let core = "\(major).\(minor).\(patch)"
        guard !prerelease.isEmpty else { return core }
        return "\(core)-\(prerelease.joined(separator: "."))"
    }

    init(major: Int, minor: Int, patch: Int, prerelease: [String] = []) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    init?(parsing raw: String) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        if cleaned.first == "v" || cleaned.first == "V" {
            cleaned.removeFirst()
        }

        // Strip SemVer 2.0.0 build metadata (+...) which does not affect precedence.
        if let plusIdx = cleaned.firstIndex(of: "+") {
            let buildMeta = cleaned[cleaned.index(after: plusIdx)...]
            guard !buildMeta.isEmpty else { return nil }
            cleaned = String(cleaned[..<plusIdx])
        }

        let coreString: String
        let prereleaseParts: [String]
        if let hyphenIdx = cleaned.firstIndex(of: "-") {
            coreString = String(cleaned[..<hyphenIdx])
            let rawPrerelease = String(cleaned[cleaned.index(after: hyphenIdx)...])
            let identifiers = rawPrerelease.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !identifiers.isEmpty,
                  identifiers.allSatisfy({ Self.isValidPrereleaseIdentifier($0) }) else {
                return nil
            }
            prereleaseParts = identifiers
        } else {
            coreString = cleaned
            prereleaseParts = []
        }

        let rawCoreParts = coreString.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard (1...3).contains(rawCoreParts.count) else { return nil }
        var numericCore: [Int] = []
        numericCore.reserveCapacity(rawCoreParts.count)
        for part in rawCoreParts {
            guard Self.isASCIIUnsignedInteger(part), let value = Int(part) else {
                return nil
            }
            numericCore.append(value)
        }

        self.major = numericCore[0]
        self.minor = numericCore.count > 1 ? numericCore[1] : 0
        self.patch = numericCore.count > 2 ? numericCore[2] : 0
        self.prerelease = prereleaseParts
    }

    private static func isASCIIUnsignedInteger(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return text.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }

    private static func isValidPrereleaseIdentifier(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return text.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 48 && v <= 57)     // 0-9
                || (v >= 65 && v <= 90)     // A-Z
                || (v >= 97 && v <= 122)    // a-z
                || v == 45                  // -
        }
    }

    static func < (lhs: AppSemanticVersion, rhs: AppSemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        // SemVer 2.0.0 §11.3: A normal version has higher precedence than a pre-release version.
        if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return false }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }

        // SemVer 2.0.0 §11.4: Compare each dot-separated identifier from left to right.
        let sharedCount = min(lhs.prerelease.count, rhs.prerelease.count)
        for index in 0..<sharedCount {
            let l = lhs.prerelease[index]
            let r = rhs.prerelease[index]
            if l == r { continue }

            let lIsNum = isASCIIUnsignedInteger(l)
            let rIsNum = isASCIIUnsignedInteger(r)
            switch (lIsNum, rIsNum) {
            case (true, true):
                if let ln = UInt64(l), let rn = UInt64(r) {
                    return ln < rn
                }
                return l < r
            case (true, false):
                return true
            case (false, true):
                return false
            case (false, false):
                return l < r
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

struct UpdateCheckResult: Equatable {
    let currentVersion: AppSemanticVersion
    let latestVersion: AppSemanticVersion
    let releaseURL: URL
    let releaseNotes: String

    var hasUpdate: Bool {
        latestVersion > currentVersion
    }
}

enum UpdateCheckerService {
    // Synchronized automatically by scripts/sync-version.sh from repo root VERSION.
    static let currentAppVersionString = "2.0.0-beta.1"
    static let defaultReleasesAPIURL = URL(string: "https://api.github.com/repos/Ya-yadesu/labelplus-app/releases/latest")!
    static let defaultAllReleasesAPIURL = URL(string: "https://api.github.com/repos/Ya-yadesu/labelplus-app/releases?per_page=20")!
    static let defaultReleasesWebURL = URL(string: "https://github.com/Ya-yadesu/labelplus-app/releases")!
    static let suppressionInterval: TimeInterval = 7 * 24 * 3600

    static var currentVersion: AppSemanticVersion {
        let bundleVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return bundleVersion.flatMap(AppSemanticVersion.init(parsing:))
            ?? AppSemanticVersion(parsing: currentAppVersionString)
            ?? AppSemanticVersion(major: 2, minor: 0, patch: 0, prerelease: ["beta", "1"])
    }

    static var currentBuildNumber: String? {
        let raw = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw, !raw.isEmpty else { return nil }
        return raw
    }

    static var displayVersionString: String {
        if let build = currentBuildNumber {
            return "\(currentVersion) (\(build))"
        }
        return "\(currentVersion)"
    }

    static func releaseAPIURL(for version: AppSemanticVersion) -> URL {
        // GitHub /releases/latest excludes pre-releases. Pre-release builds query /releases
        // so testers receive newer beta/rc builds as well as the final stable release.
        version.isPrerelease ? defaultAllReleasesAPIURL : defaultReleasesAPIURL
    }

    static func shouldRunAutoCheck(now: Date = Date(), lastSuppressedTimestamp: TimeInterval) -> Bool {
        guard lastSuppressedTimestamp > 0 else { return true }
        return now.timeIntervalSince1970 - lastSuppressedTimestamp >= suppressionInterval
    }

    static func checkLatestRelease(apiURL: URL? = nil) async throws -> UpdateCheckResult {
        let current = currentVersion
        let resolvedURL = apiURL ?? releaseAPIURL(for: current)

        var request = URLRequest(url: resolvedURL, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("LabelPlus-macOS/\(current)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 200
        return try handleHTTPResponse(
            statusCode: statusCode,
            data: data,
            currentVersion: current,
            includePrereleases: current.isPrerelease
        )
    }

    static func handleHTTPResponse(
        statusCode: Int,
        data: Data,
        currentVersion: AppSemanticVersion,
        includePrereleases: Bool? = nil
    ) throws -> UpdateCheckResult {
        // Repository has no published Releases yet -> gracefully report no update available
        if statusCode == 404 {
            return UpdateCheckResult(
                currentVersion: currentVersion,
                latestVersion: currentVersion,
                releaseURL: defaultReleasesWebURL,
                releaseNotes: ""
            )
        }
        guard (200...299).contains(statusCode) else {
            throw NSError(
                domain: "UpdateCheckerService",
                code: statusCode,
                userInfo: [NSLocalizedDescriptionKey: "检查更新失败（HTTP \(statusCode)）"]
            )
        }
        return try parseReleaseResponse(
            data: data,
            currentVersion: currentVersion,
            includePrereleases: includePrereleases
        )
    }

    static func parseReleaseResponse(
        data: Data,
        currentVersion: AppSemanticVersion,
        includePrereleases: Bool? = nil
    ) throws -> UpdateCheckResult {
        let allowPrereleases = includePrereleases ?? currentVersion.isPrerelease
        let jsonObject = try JSONSerialization.jsonObject(with: data)

        if let dict = jsonObject as? [String: Any] {
            guard let candidate = parseReleaseDictionary(dict) else {
                throw NSError(
                    domain: "UpdateCheckerService",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "无法解析最新版本号"]
                )
            }
            return UpdateCheckResult(
                currentVersion: currentVersion,
                latestVersion: candidate.version,
                releaseURL: candidate.url,
                releaseNotes: candidate.notes
            )
        }

        if let array = jsonObject as? [[String: Any]] {
            let best = array
                .compactMap(parseReleaseDictionary)
                .filter { !$0.isDraft && (allowPrereleases || !$0.isPrerelease) }
                .max { $0.version < $1.version }

            guard let best else {
                return UpdateCheckResult(
                    currentVersion: currentVersion,
                    latestVersion: currentVersion,
                    releaseURL: defaultReleasesWebURL,
                    releaseNotes: ""
                )
            }
            return UpdateCheckResult(
                currentVersion: currentVersion,
                latestVersion: best.version,
                releaseURL: best.url,
                releaseNotes: best.notes
            )
        }

        throw NSError(
            domain: "UpdateCheckerService",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "无法解析最新版本号"]
        )
    }

    private struct ParsedRelease {
        let version: AppSemanticVersion
        let url: URL
        let notes: String
        let isDraft: Bool
        let isPrerelease: Bool
    }

    private static func parseReleaseDictionary(_ dict: [String: Any]) -> ParsedRelease? {
        guard let tagName = dict["tag_name"] as? String,
              let version = AppSemanticVersion(parsing: tagName) else {
            return nil
        }
        let htmlURL = (dict["html_url"] as? String).flatMap(URL.init(string:)) ?? defaultReleasesWebURL
        let notes = (dict["body"] as? String) ?? ""
        let isDraft = (dict["draft"] as? Bool) ?? false
        let isPrereleaseFlag = (dict["prerelease"] as? Bool) ?? false
        return ParsedRelease(
            version: version,
            url: htmlURL,
            notes: notes,
            isDraft: isDraft,
            isPrerelease: isPrereleaseFlag || version.isPrerelease
        )
    }
}
