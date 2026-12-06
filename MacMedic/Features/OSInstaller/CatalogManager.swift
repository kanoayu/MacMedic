import Foundation
import Combine

struct MacOSInstallerEntry: Identifiable, Codable, Sendable, Hashable {
    var id: String { productID }
    let productID: String
    let title: String
    let version: String
    let build: String
    let pkgURL: String
    let sizeBytes: Int64
    let postDate: String

    var displayLabel: String {
        "\(title) \(version) (Build \(build))"
    }
}

@MainActor
final class CatalogManager: ObservableObject {
    static let shared = CatalogManager()

    static let catalogURL = "https://swscan.apple.com/content/catalogs/others/index-27-26-15-14-13-12-10.16-10.15-10.14-10.13-10.12-10.11-10.10-10.9-mountainlion-lion-snowleopard-leopard.merged-1.sucatalog"
    static let fallbackCatalogURL = "https://swscan.apple.com/content/catalogs/others/index-15-14-13-12-10.16-10.15-10.14-10.13-10.12-10.11-10.10-10.9-mountainlion-lion-snowleopard-leopard.merged-1.sucatalog"

    @Published private(set) var entries: [MacOSInstallerEntry] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastUpdated: Date?

    private let cacheURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("MacMedic", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("macos_installers_catalog_v3.json")
    }()

    private init() {
        loadCached()
    }

    func loadCached() {
        guard let data = try? Data(contentsOf: cacheURL),
              let saved = try? JSONDecoder().decode([MacOSInstallerEntry].self, from: data),
              !saved.isEmpty else { return }
        entries = saved
    }

    func refreshFromAppleServer() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let fetched = await Task.detached(priority: .userInitiated) {
            await Self.fetchCatalogEntries()
        }.value

        guard !fetched.isEmpty else { return }
        entries = fetched
        lastUpdated = Date()
        if let encoded = try? JSONEncoder().encode(fetched) {
            try? encoded.write(to: cacheURL, options: .atomic)
        }
    }

    nonisolated private static func fetchCatalogEntries() async -> [MacOSInstallerEntry] {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sucatalog-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: tmp) }

        var ok = await Shell.runAsync("/usr/bin/curl -fsSL --connect-timeout 15 --max-time 45 -o \(Shell.quote(tmp.path)) \(Shell.quote(catalogURL))").succeeded
        if !ok {
            ok = await Shell.runAsync("/usr/bin/curl -fsSL --connect-timeout 15 --max-time 45 -o \(Shell.quote(tmp.path)) \(Shell.quote(fallbackCatalogURL))").succeeded
        }
        guard ok,
              let data = try? Data(contentsOf: tmp, options: .mappedIfSafe),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let products = plist["Products"] as? [String: [String: Any]] else {
            return []
        }

        struct Candidate {
            let productID: String
            let pkgURL: String
            let pkgSize: Int64
            let distURL: String?
            let postDate: String
        }

        var candidates: [Candidate] = []
        let df = ISO8601DateFormatter()

        for (pid, prod) in products {
            guard let packages = prod["Packages"] as? [[String: Any]] else { continue }
            guard let iaPkg = packages.first(where: { ($0["URL"] as? String)?.hasSuffix("InstallAssistant.pkg") == true }),
                  let pkgURL = iaPkg["URL"] as? String else { continue }

            let size = (iaPkg["Size"] as? NSNumber)?.int64Value ?? 0
            let dists = prod["Distributions"] as? [String: String]
            let distURL = dists?["Japanese"] ?? dists?["ja"] ?? dists?["English"] ?? dists?.values.first
            let dateStr = (prod["PostDate"] as? Date).map { df.string(from: $0) } ?? ""

            candidates.append(Candidate(productID: pid, pkgURL: pkgURL, pkgSize: size, distURL: distURL, postDate: dateStr))
        }

        var resolved: [MacOSInstallerEntry] = []
        await withTaskGroup(of: MacOSInstallerEntry?.self) { group in
            for c in candidates {
                group.addTask {
                    let meta = await fetchDistMetadata(distURL: c.distURL)
                    guard let ver = meta.version, !ver.isEmpty else { return nil }
                    let title = meta.title ?? macOSMarketingTitle(for: ver)
                    let build = meta.build ?? "Official"
                    return MacOSInstallerEntry(
                        productID: c.productID,
                        title: title,
                        version: ver,
                        build: build,
                        pkgURL: c.pkgURL,
                        sizeBytes: c.pkgSize,
                        postDate: c.postDate
                    )
                }
            }
            for await item in group {
                if let item { resolved.append(item) }
            }
        }

        return resolved.sorted { lhs, rhs in
            let cmp = VersionComparator.compare(lhs.version, rhs.version)
            if cmp != .orderedSame { return cmp == .orderedDescending }
            return lhs.build > rhs.build
        }
    }

    nonisolated private static func fetchDistMetadata(distURL: String?) async -> (title: String?, version: String?, build: String?) {
        guard let distURL, !distURL.isEmpty else { return (nil, nil, nil) }
        let res = await Shell.runAsync("/usr/bin/curl -fsSL --connect-timeout 10 --max-time 15 \(Shell.quote(distURL))")
        guard res.succeeded, !res.output.isEmpty else { return (nil, nil, nil) }

        let xml = res.output
        let version = extractPlistValue(in: xml, key: "VERSION")
        let build = extractPlistValue(in: xml, key: "BUILD")
        var title = extractTag(in: xml, tag: "title")
        if let t = title, (t == "SU_TITLE" || t.isEmpty) { title = nil }
        if let v = version, title == nil {
            title = macOSMarketingTitle(for: v)
        }
        return (title, version, build)
    }

    nonisolated private static func extractPlistValue(in text: String, key: String) -> String? {
        let pattern = "<key>\(key)</key>\\s*<string>([^<]+)</string>"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func extractTag(in text: String, tag: String) -> String? {
        let pattern = "<\(tag)>([^<]+)</\(tag)>"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func macOSMarketingTitle(for version: String) -> String {
        let major = Int(version.split(separator: ".").first ?? "0") ?? 0
        switch major {
        case 27: return "macOS Golden Gate"
        case 26: return "macOS Tahoe"
        case 15: return "macOS Sequoia"
        case 14: return "macOS Sonoma"
        case 13: return "macOS Ventura"
        case 12: return "macOS Monterey"
        case 11: return "macOS Big Sur"
        default: return "macOS \(major)"
        }
    }
}
