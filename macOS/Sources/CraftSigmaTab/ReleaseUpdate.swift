import Foundation

struct ReleaseUpdate {
    let version: String
    let page: URL

    private static let catalog = URL(string: "https://api.github.com/repos/asyakovenko/craft-sigmatab/releases?per_page=100")!

    enum CheckError: Error {
        case catalogUnavailable
        case invalidInstalledVersion
        case noCompatibleRelease
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let state: String
        }

        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    private struct Version: Comparable {
        let numbers: [Int]
        let label: String

        var isStable: Bool { numbers[3] == 3 }

        init?(_ text: String) {
            let pattern = #/v?((0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-(alpha|beta|rc)\.(0|[1-9][0-9]*))?)(?:\+[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*)?/#
            guard let match = text.wholeMatch(of: pattern),
                  let major = Int(match.2), let minor = Int(match.3), let patch = Int(match.4) else { return nil }
            let stage = ["alpha": 0, "beta": 1, "rc": 2][String(match.5 ?? "")] ?? 3
            guard let number = Int(match.6 ?? "0") else { return nil }
            numbers = [major, minor, patch, stage, number]
            label = String(match.1)
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.numbers.lexicographicallyPrecedes(rhs.numbers)
        }
    }

    static func installedVersion(in info: [String: Any]?) -> String? {
        for key in ["CraftSigmaTabReleaseVersion", "CFBundleShortVersionString"] {
            guard let value = (info?[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { continue }
            return value
        }
        return nil
    }

    static func check(installed: String) async throws -> Self? {
        guard Version(installed) != nil else { throw CheckError.invalidInstalledVersion }
        var request = URLRequest(url: catalog, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == catalog.scheme, http.url?.host == catalog.host else {
            throw CheckError.catalogUnavailable
        }
        return try available(in: data, installed: installed)
    }

    static func available(in data: Data, installed: String) throws -> Self? {
        guard let current = Version(installed) else { throw CheckError.invalidInstalledVersion }
        let releases = try JSONDecoder().decode([Release].self, from: data)
        let compatible = releases.compactMap { release -> (version: Version, page: URL)? in
            guard !release.draft,
                  let version = Version(release.tag_name),
                  !current.isStable || (version.isStable && !release.prerelease) else { return nil }
            let prefix = "Craft-SigmaTab-\(version.label)-"
            guard release.assets.contains(where: {
                $0.state == "uploaded" && ($0.name == prefix + "macos-arm64.dmg" || $0.name == prefix + "macOS-AppleSilicon.dmg")
            }),
            let page = URL(string: "https://github.com/asyakovenko/craft-sigmatab/releases/tag/\(release.tag_name)") else { return nil }
            return (version, page)
        }
        guard let latest = compatible.max(by: { $0.version < $1.version }) else { throw CheckError.noCompatibleRelease }
        guard latest.version > current else { return nil }
        return Self(version: latest.version.label, page: latest.page)
    }
}
