import Foundation

struct AppSemanticVersion: Comparable, Equatable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    var description: String {
        "\(major).\(minor).\(patch)"
    }

    init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    init?(parsing raw: String) {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        let core = cleaned.split(separator: "-", maxSplits: 1).first.map(String.init) ?? cleaned
        let parts = core.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty else { return nil }
        self.major = parts[0]
        self.minor = parts.count > 1 ? parts[1] : 0
        self.patch = parts.count > 2 ? parts[2] : 0
    }

    static func < (lhs: AppSemanticVersion, rhs: AppSemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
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
    static let currentAppVersionString = "0.1.0"
    static let defaultReleasesAPIURL = URL(string: "https://api.github.com/repos/Ya-yadesu/labelplus-app/releases/latest")!
    static let defaultReleasesWebURL = URL(string: "https://github.com/Ya-yadesu/labelplus-app/releases")!
    static let suppressionInterval: TimeInterval = 7 * 24 * 3600

    static var currentVersion: AppSemanticVersion {
        let bundleVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return bundleVersion.flatMap(AppSemanticVersion.init(parsing:))
            ?? AppSemanticVersion(parsing: currentAppVersionString)
            ?? AppSemanticVersion(major: 0, minor: 1, patch: 0)
    }

    static func shouldRunAutoCheck(now: Date = Date(), lastSuppressedTimestamp: TimeInterval) -> Bool {
        guard lastSuppressedTimestamp > 0 else { return true }
        return now.timeIntervalSince1970 - lastSuppressedTimestamp >= suppressionInterval
    }

    static func checkLatestRelease(apiURL: URL = defaultReleasesAPIURL) async throws -> UpdateCheckResult {
        var request = URLRequest(url: apiURL, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("LabelPlus-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 200
        return try handleHTTPResponse(
            statusCode: statusCode,
            data: data,
            currentVersion: currentVersion
        )
    }

    static func handleHTTPResponse(
        statusCode: Int,
        data: Data,
        currentVersion: AppSemanticVersion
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
        return try parseReleaseResponse(data: data, currentVersion: currentVersion)
    }

    static func parseReleaseResponse(
        data: Data,
        currentVersion: AppSemanticVersion
    ) throws -> UpdateCheckResult {
        let jsonObject = try JSONSerialization.jsonObject(with: data)
        let releaseDict: [String: Any]?
        if let dict = jsonObject as? [String: Any] {
            releaseDict = dict
        } else if let array = jsonObject as? [[String: Any]] {
            releaseDict = array.first
        } else {
            releaseDict = nil
        }

        guard let releaseDict,
              let tagName = releaseDict["tag_name"] as? String,
              let latest = AppSemanticVersion(parsing: tagName) else {
            throw NSError(
                domain: "UpdateCheckerService",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "无法解析最新版本号"]
            )
        }

        let htmlURL = (releaseDict["html_url"] as? String).flatMap(URL.init(string:)) ?? defaultReleasesWebURL
        let notes = (releaseDict["body"] as? String) ?? ""
        return UpdateCheckResult(
            currentVersion: currentVersion,
            latestVersion: latest,
            releaseURL: htmlURL,
            releaseNotes: notes
        )
    }
}
