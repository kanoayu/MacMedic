import Foundation
import AppKit

enum LeftoverCategory: String, CaseIterable, Identifiable, Sendable {
    case launchAgent        = "起動エージェント"
    case launchDaemon       = "システムデーモン"
    case applicationSupport = "Application Support"
    case caches             = "キャッシュ"
    case preferences        = "環境設定"
    case containers         = "コンテナ"
    case savedState         = "保存状態"
    case httpStorages       = "HTTPストレージ"
    case webKit             = "WebKitデータ"
    case logs               = "ログ"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .launchAgent, .launchDaemon: return "bolt.slash.fill"
        case .applicationSupport:         return "folder.fill"
        case .caches:                     return "internaldrive.fill"
        case .preferences:                return "slider.horizontal.3"
        case .containers:                 return "shippingbox.fill"
        case .savedState:                 return "clock.arrow.circlepath"
        case .httpStorages:               return "network"
        case .webKit:                     return "safari.fill"
        case .logs:                       return "doc.text.fill"
        }
    }
}

enum LeftoverConfidence: String, CaseIterable, Identifiable, Sendable {
    case high   = "高確度"
    case medium = "要確認"

    var id: String { rawValue }
}

enum LeftoverFilter: String, CaseIterable, Identifiable {
    case all        = "すべて"
    case highOnly   = "高確度のみ"
    case mediumOnly = "要確認のみ"

    var id: String { rawValue }
}

enum LeftoverRemovalMode: String, CaseIterable, Identifiable {
    case trash     = "ゴミ箱に移動（推奨）"
    case permanent = "完全に削除"

    var id: String { rawValue }
}

enum SelectionPreset {
    case highConfidenceOnly
    case allVisible
    case none
}

enum CleanOutcome {
    case completed
    case cancelled
}

nonisolated struct LeftoverItem: Identifiable, Sendable, Hashable {
    var id: String { path }
    let name: String
    let groupKey: String
    let displayAppName: String
    let path: String
    let category: LeftoverCategory
    let confidence: LeftoverConfidence
    var sizeBytes: Int64
    let reason: String
    let launchLabel: String?
    var isSelected: Bool
}

struct LeftoverGroup: Identifiable {
    let id: String
    let displayName: String
    let confidence: LeftoverConfidence
    let items: [LeftoverItem]

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.sizeBytes } }
    var selectedCount: Int { items.filter(\.isSelected).count }
    var allSelected: Bool { !items.isEmpty && selectedCount == items.count }
}

nonisolated struct LeftoverScanResult: Sendable {
    let items: [LeftoverItem]
    let installedAppCount: Int
    let scannedLocations: Int
}

struct LeftoverCleanSummary {
    let outcome: CleanOutcome
    let removedCount: Int
    let skippedCount: Int
    let freedBytes: Int64
    let removedPaths: Set<String>
}

final class LeftoverIgnoreStore {
    static let shared = LeftoverIgnoreStore()

    private let key = "macmedic.leftovers.ignoredPaths.v3"
    private let defaults = UserDefaults.standard

    private init() {}

    func all() -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    func add(_ paths: [String]) {
        var current = all()
        paths.forEach { current.insert($0) }
        defaults.set(Array(current).sorted(), forKey: key)
    }

    func remove(_ path: String) {
        var current = all()
        current.remove(path)
        defaults.set(Array(current).sorted(), forKey: key)
    }

    func clearAll() {
        defaults.removeObject(forKey: key)
    }
}

nonisolated struct InstalledInventory: Sendable {
    let bundleIDs: Set<String>
    let appNames: Set<String>
    let vendorPrefixes: Set<String>
    let activeLaunchLabels: Set<String>
    let appCount: Int
}

nonisolated enum LeftoverScanner {
    private static let validTLDs: Set<String> = [
        "com", "org", "net", "io", "app", "co", "jp", "de", "uk", "fr", "ch",
        "dev", "me", "tv", "cc", "info", "biz", "edu", "gov", "ai", "xyz",
        "ru", "cn", "kr", "tw", "se", "nl", "au", "ca", "eu", "gg", "sh",
        "so", "to", "us", "fm", "im", "in", "it", "es", "pl", "cz", "at",
        "be", "dk", "fi", "no", "nz", "sg", "hk", "br", "mx", "pro", "tech",
        "cloud", "design", "software", "tools", "studio", "games", "media",
    ]

    private static let protectedPrefixes: [String] = [
        "com.apple.", "group.com.apple.", "systemgroup.com.apple.",
        "apple.", "org.cups.", "org.ntp.", "org.apache.", "org.postfix.",
        "org.openldap.", "org.freedesktop.", "org.macosforge.",
        "org.swift.", "com.segment.", "com.kanoayu.macmedic",
    ]

    private static let protectedNames: Set<String> = [
        "(null)", "addressbook", "animoji", "app store", "appexit", "apple",
        "askpermission", "assistant", "audio", "automator", "baseband", "byhost",
        "caches", "callhistorydb", "callhistorytransactions", "campouiinternal",
        "categories", "cef", "clouddocs", "cloudkit", "controlcenter",
        "coresimulator", "crashreporter", "databases", "developer",
        "diagnosticreports", "diagnosticreportsfornewhardware",
        "differentialprivacy", "dock", "facetime", "fileprovider", "final cut",
        "garageband", "geoservices", "helpviewer", "icloud", "icdd",
        "identityservices", "imcore", "knowledge", "logic", "mail", "maps",
        "mediaanalysisd", "messages", "metadata", "mobilesync", "motion",
        "music", "network", "notes", "notificationcenter", "passkit", "photos",
        "photossearch.aapbz", "podcasts", "privacypreservingmeasurement",
        "proapps", "quick look", "reminders", "safari", "screentime",
        "script editor", "services", "siri", "sirittsservice", "spotlight",
        "studentd", "syncservices", "system", "tips", "trustedpeershelper",
        "tv", "videosubscriptionsd", "voice", "webpush", "xcode",
        "systemconfiguration", "homebrew", "python", "node", "npm", "yarn",
        "pnpm", "deno", "bun", "ruby", "go", "rust", "cargo", "rustup",
        "java", "oracle", "openjdk", "llvm", "clang", "git", "github", "ssh",
        "gnupg", "docker", "colima", "podman", "aws", "gcloud",
        "google-cloud-sdk", "azure", "firebase", "antigravity",
        "antigravity ide", "gemini", "claude", "codex", "openai", "anthropic",
        "macmedic", "kanoayu", "code", "vscode", "cursor", "comfyui", "pip",
        "pipx", "poetry", "virtualenv", "hatch", "uv", "conda", "miniconda",
        "anaconda", "perl", "php", "composer", "swiftpm", "cocoapods",
        "carthage", "mint", "mise", "asdf", "rbenv", "pyenv", "nvm", "volta",
        "starship", "oh-my-zsh", "tmux", "vim", "nvim",
    ]

    private static let sharedVendorComponents: Set<String> = [
        "keystone", "googleupdater", "updater", "update", "autoupdate",
        "armdc", "armdchelper", "ccxprocess", "adobedesktopservice",
        "adobecreativecloud", "acc", "ccd", "dunamis", "ipc", "licensing",
        "licensed", "eden", "crashpad", "breakpad", "crashreporter",
        "telemetry", "metrics", "analytics", "sync", "syncreporter",
        "wdav", "defender", "onedrivestandaloneupdater", "sparkle",
        "helper", "agent", "daemon", "service", "launcher", "menu", "loginhelper",
    ]

    static func scan(ignored: Set<String>) async -> LeftoverScanResult {
        let inventory = await buildInventory()

        let raw = await Task.detached(priority: .userInitiated) {
            let home = NSHomeDirectory()
            var found: [LeftoverItem] = []
            var locations = 0

            let launchDirs: [(String, LeftoverCategory)] = [
                ("\(home)/Library/LaunchAgents", .launchAgent),
                ("/Library/LaunchAgents", .launchAgent),
                ("/Library/LaunchDaemons", .launchDaemon),
            ]
            for (dir, cat) in launchDirs {
                locations += 1
                found += scanLaunchDir(dir, category: cat, ignored: ignored)
            }

            let targets: [(String, LeftoverCategory, ScanMode)] = [
                ("\(home)/Library/Containers", .containers, .bundleIDOnly),
                ("\(home)/Library/Saved Application State", .savedState, .bundleIDOnly),
                ("\(home)/Library/HTTPStorages", .httpStorages, .bundleIDOnly),
                ("\(home)/Library/WebKit", .webKit, .bundleIDOnly),
                ("\(home)/Library/Caches", .caches, .bundleIDOnly),
                ("\(home)/Library/Preferences", .preferences, .bundleIDOnly),
                ("/Library/Preferences", .preferences, .bundleIDOnly),
                ("\(home)/Library/Application Support", .applicationSupport, .bundleIDAndName),
                ("/Library/Application Support", .applicationSupport, .bundleIDOnly),
                ("\(home)/Library/Logs", .logs, .bundleIDAndName),
            ]

            for (dir, cat, mode) in targets {
                locations += 1
                found += scanLibraryDir(dir, category: cat, mode: mode, inventory: inventory, ignored: ignored)
            }

            let merged = mergeRelatedGroups(deduplicate(found))
            let sized = merged.map { item -> LeftoverItem in
                var copy = item
                copy.sizeBytes = CacheCleanerEngine.fastEntrySize(atPath: item.path)
                return copy
            }
            return (sized, locations)
        }.value

        let sorted = raw.0.sorted { lhs, rhs in
            if lhs.confidence != rhs.confidence { return lhs.confidence == .high }
            if lhs.sizeBytes != rhs.sizeBytes { return lhs.sizeBytes > rhs.sizeBytes }
            return lhs.displayAppName.localizedCaseInsensitiveCompare(rhs.displayAppName) == .orderedAscending
        }

        return LeftoverScanResult(items: sorted, installedAppCount: inventory.appCount, scannedLocations: raw.1)
    }

    private static func buildInventory() async -> InstalledInventory {
        let spotlight = await Shell.runAsync("mdfind 'kMDItemContentType == \"com.apple.application-bundle\"' 2>/dev/null")
        let runningIDs = await MainActor.run {
            NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() }
        }
        let runningNames = await MainActor.run {
            NSWorkspace.shared.runningApplications.compactMap { $0.localizedName?.lowercased() }
        }

        return await Task.detached(priority: .userInitiated) {
            let home = NSHomeDirectory()
            var urls = collectBundles(home: home)

            for line in spotlight.output.split(separator: "\n") {
                let p = String(line)
                guard p.hasSuffix(".app") else { continue }
                guard !p.contains("/.Trash/"), !p.contains("/DerivedData/"), !p.contains("/build/Build/") else { continue }
                urls.insert(URL(fileURLWithPath: p))
            }

            var ids = Set(runningIDs)
            var names = Set(runningNames)
            var vendors: Set<String> = []
            var activeLabels: Set<String> = []

            if let selfID = Bundle.main.bundleIdentifier?.lowercased() {
                ids.insert(selfID)
            }

            for url in urls {
                registerBundle(at: url, ids: &ids, names: &names, vendors: &vendors)
                registerNested(in: url, ids: &ids, names: &names, vendors: &vendors)
            }

            registerHelpers(ids: &ids, names: &names, vendors: &vendors)
            registerActiveLaunch(home: home, labels: &activeLabels, ids: &ids, vendors: &vendors)
            registerBrew(names: &names)

            return InstalledInventory(
                bundleIDs: ids,
                appNames: names,
                vendorPrefixes: vendors,
                activeLaunchLabels: activeLabels,
                appCount: urls.count
            )
        }.value
    }

    private static func collectBundles(home: String) -> Set<URL> {
        let fm = FileManager.default
        let roots: [(String, Int)] = [
            ("/Applications", 3), ("\(home)/Applications", 3),
            ("/System/Applications", 2), ("/System/Library/CoreServices", 2),
            ("/Library/Input Methods", 2), ("\(home)/Library/Input Methods", 2),
            ("/Library/PreferencePanes", 2), ("\(home)/Library/PreferencePanes", 2),
            ("/Library/Application Support", 3),
        ]
        var found: Set<URL> = []

        for (root, maxDepth) in roots {
            guard let en = fm.enumerator(
                at: URL(fileURLWithPath: root),
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsPackageDescendants, .skipsHiddenFiles]
            ) else { continue }

            for case let url as URL in en {
                let ext = url.pathExtension.lowercased()
                if ext == "app" || ext == "prefpane" {
                    found.insert(url)
                    en.skipDescendants()
                    continue
                }
                if en.level >= maxDepth { en.skipDescendants() }
            }
        }
        return found
    }

    private static func registerBundle(at url: URL, ids: inout Set<String>, names: inout Set<String>, vendors: inout Set<String>) {
        addNameVariants(url.deletingPathExtension().lastPathComponent, into: &names)
        guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) else { return }

        if let bid = info["CFBundleIdentifier"] as? String, !bid.isEmpty {
            let lower = bid.lowercased()
            ids.insert(lower)
            if let v = vendorPrefix(of: lower) { vendors.insert(v) }
            if let vn = vendorName(of: lower) { names.insert(vn) }
        }
        if let dn = info["CFBundleDisplayName"] as? String { addNameVariants(dn, into: &names) }
        if let bn = info["CFBundleName"] as? String { addNameVariants(bn, into: &names) }
    }

    private static func registerNested(in appURL: URL, ids: inout Set<String>, names: inout Set<String>, vendors: inout Set<String>) {
        let subs = ["Contents/PlugIns", "Contents/Library/LoginItems", "Contents/XPCServices", "Contents/Helpers", "Contents/Support"]
        for sub in subs {
            guard let entries = try? FileManager.default.contentsOfDirectory(at: appURL.appendingPathComponent(sub), includingPropertiesForKeys: nil) else {
                continue
            }
            for e in entries where ["app", "appex", "xpc", "bundle", "plugin"].contains(e.pathExtension.lowercased()) {
                registerBundle(at: e, ids: &ids, names: &names, vendors: &vendors)
            }
        }
    }

    private static func registerHelpers(ids: inout Set<String>, names: inout Set<String>, vendors: inout Set<String>) {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: "/Library/PrivilegedHelperTools") else { return }
        for e in entries {
            let lower = e.lowercased()
            ids.insert(lower)
            if let v = vendorPrefix(of: lower) { vendors.insert(v) }
            if let vn = vendorName(of: lower) { names.insert(vn) }
        }
    }

    private static func registerActiveLaunch(home: String, labels: inout Set<String>, ids: inout Set<String>, vendors: inout Set<String>) {
        let fm = FileManager.default
        for dir in ["\(home)/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"] {
            guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for file in files where file.hasSuffix(".plist") {
                let full = (dir as NSString).appendingPathComponent(file)
                guard let plist = NSDictionary(contentsOfFile: full),
                      let prog = launchProgram(from: plist),
                      fm.fileExists(atPath: prog) else { continue }

                let label = ((plist["Label"] as? String) ?? (file as NSString).deletingPathExtension).lowercased()
                labels.insert(label)
                ids.insert(label)
                let segs = label.split(separator: ".")
                if segs.count >= 3 { ids.insert("\(segs[0]).\(segs[1]).\(segs[2])") }
                if let v = vendorPrefix(of: label) { vendors.insert(v) }
            }
        }
    }

    private static func registerBrew(names: inout Set<String>) {
        let fm = FileManager.default
        for dir in ["/opt/homebrew/Cellar", "/usr/local/Cellar", "/opt/homebrew/Caskroom", "/usr/local/Caskroom"] {
            guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            entries.forEach { addNameVariants($0, into: &names) }
        }
    }

    private static func scanLaunchDir(_ dir: String, category: LeftoverCategory, ignored: Set<String>) -> [LeftoverItem] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
        var out: [LeftoverItem] = []

        for file in files where file.hasSuffix(".plist") && !file.hasPrefix(".") {
            let full = (dir as NSString).appendingPathComponent(file)
            guard !ignored.contains(full) else { continue }
            let baseLower = (file as NSString).deletingPathExtension.lowercased()
            guard !isProtectedID(baseLower) else { continue }

            guard let plist = NSDictionary(contentsOfFile: full),
                  let prog = launchProgram(from: plist),
                  prog.hasPrefix("/"),
                  !fm.fileExists(atPath: prog) else { continue }

            if prog.hasPrefix("/bin/") || prog.hasPrefix("/usr/bin/") || prog.hasPrefix("/usr/sbin/") {
                continue
            }

            let label = (plist["Label"] as? String) ?? (file as NSString).deletingPathExtension
            out.append(LeftoverItem(
                name: file,
                groupKey: normalizedGroupKey(from: label),
                displayAppName: friendlyName(from: label, fallbackPath: prog),
                path: full,
                category: category,
                confidence: .high,
                sizeBytes: 0,
                reason: "参照先のプログラムが存在しません（\(URL(fileURLWithPath: prog).lastPathComponent)）",
                launchLabel: label,
                isSelected: true
            ))
        }
        return out
    }

    private static func launchProgram(from plist: NSDictionary) -> String? {
        if let args = plist["ProgramArguments"] as? [String], let first = args.first, !first.isEmpty {
            return first
        }
        return plist["Program"] as? String
    }

    private enum ScanMode {
        case bundleIDOnly
        case bundleIDAndName
    }

    private static func scanLibraryDir(
        _ dir: String,
        category: LeftoverCategory,
        mode: ScanMode,
        inventory: InstalledInventory,
        ignored: Set<String>
    ) -> [LeftoverItem] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
        var out: [LeftoverItem] = []

        for entry in entries where !entry.hasPrefix(".") && UUID(uuidString: entry) == nil {
            let full = (dir as NSString).appendingPathComponent(entry)
            guard !ignored.contains(full) else { continue }

            if let attrs = try? fm.attributesOfItem(atPath: full),
               attrs[.type] as? FileAttributeType == .typeSymbolicLink {
                continue
            }

            if let item = evaluate(entry: entry, fullPath: full, category: category, mode: mode, inventory: inventory) {
                out.append(item)
            }
        }
        return out
    }

    private static func evaluate(
        entry: String,
        fullPath: String,
        category: LeftoverCategory,
        mode: ScanMode,
        inventory: InstalledInventory
    ) -> LeftoverItem? {
        let stripped = stripSuffixes(entry)
        let strippedLower = stripped.lowercased()
        guard strippedLower.count >= 3, !strippedLower.allSatisfy(\.isNumber) else { return nil }
        guard !protectedNames.contains(strippedLower), !isProtectedID(strippedLower) else { return nil }

        let effective = stripTeamID(stripped)
        let effectiveLower = effective.lowercased()
        guard !isProtectedID(effectiveLower) else { return nil }

        if isReverseDNS(effectiveLower) {
            guard !matchesInstalled(effectiveLower, inventory: inventory) else { return nil }
            let vendorActive = vendorPrefix(of: effectiveLower).map { inventory.vendorPrefixes.contains($0) } ?? false
            if vendorActive && isSharedComponent(effectiveLower) { return nil }

            let conf: LeftoverConfidence = vendorActive ? .medium : .high
            return LeftoverItem(
                name: entry,
                groupKey: normalizedGroupKey(from: effective),
                displayAppName: friendlyName(from: effective, fallbackPath: nil),
                path: fullPath,
                category: category,
                confidence: conf,
                sizeBytes: 0,
                reason: vendorActive ? "同一開発元の別製品はありますが、このアプリ本体は未導入です" : "対応するインストール済みアプリが見つかりませんでした",
                launchLabel: nil,
                isSelected: conf == .high
            )
        }

        guard mode == .bundleIDAndName else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue else { return nil }

        let compact = compactName(stripped)
        guard compact.count >= 3, !inventory.appNames.contains(strippedLower), !inventory.appNames.contains(compact) else {
            return nil
        }

        let fuzzy = inventory.appNames.contains { inst in
            inst.count >= 4 && (compact == inst || inst.contains(compact) || compact.contains(inst))
        }
        guard !fuzzy else { return nil }

        return LeftoverItem(
            name: entry,
            groupKey: "name:\(compact)",
            displayAppName: stripped,
            path: fullPath,
            category: category,
            confidence: .medium,
            sizeBytes: 0,
            reason: "一致するアプリ名が見つかりませんでした（内容を確認してください）",
            launchLabel: nil,
            isSelected: false
        )
    }

    private static func matchesInstalled(_ candidate: String, inventory: InstalledInventory) -> Bool {
        if inventory.bundleIDs.contains(candidate) || inventory.activeLaunchLabels.contains(candidate) {
            return true
        }
        for inst in inventory.bundleIDs {
            if candidate.hasPrefix(inst + ".") || candidate.hasPrefix(inst + "-") || inst.hasPrefix(candidate + ".") {
                return true
            }
        }
        let parts = candidate.split(separator: ".").map(String.init)
        if parts.count >= 3 {
            let prod = compactName(parts[2])
            if prod.count >= 4 && inventory.appNames.contains(prod) { return true }
        }
        return false
    }

    private static func isProtectedID(_ id: String) -> Bool {
        protectedPrefixes.contains { id.hasPrefix($0) }
    }

    private static func isReverseDNS(_ text: String) -> Bool {
        let parts = text.split(separator: ".")
        guard parts.count >= 3 else { return false }
        return validTLDs.contains(String(parts[0]))
    }

    private static func stripSuffixes(_ name: String) -> String {
        var r = name
        for s in [".LSSharedFileList.plist", ".savedState", ".binarycookies", ".plist"] where r.hasSuffix(s) {
            r = String(r.dropLast(s.count))
        }
        return r
    }

    private static func stripTeamID(_ text: String) -> String {
        let parts = text.split(separator: ".", maxSplits: 1)
        guard parts.count == 2 else { return text }
        let head = String(parts[0])
        return (head.count == 10 && head.allSatisfy { $0.isUppercase || $0.isNumber }) ? String(parts[1]) : text
    }

    private static func vendorPrefix(of id: String) -> String? {
        let p = id.split(separator: ".")
        return p.count >= 2 ? "\(p[0]).\(p[1])" : nil
    }

    private static func vendorName(of id: String) -> String? {
        let p = id.split(separator: ".")
        guard p.count >= 2 else { return nil }
        let c = compactName(String(p[1]))
        return c.count >= 3 ? c : nil
    }

    private static func isSharedComponent(_ id: String) -> Bool {
        id.split(separator: ".").dropFirst(2).map { $0.lowercased() }.contains { part in
            sharedVendorComponents.contains { part == $0 || part.contains($0) }
        }
    }

    private static func addNameVariants(_ raw: String, into set: inout Set<String>) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty else { return }
        set.insert(t)
        let c = compactName(t)
        if !c.isEmpty { set.insert(c) }
    }

    private static func compactName(_ raw: String) -> String {
        raw.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func normalizedGroupKey(from id: String) -> String {
        let p = id.lowercased().split(separator: ".").map(String.init)
        return p.count >= 3 ? "\(p[0]).\(p[1]).\(p[2])" : id.lowercased()
    }

    private static func friendlyName(from id: String, fallbackPath: String?) -> String {
        if let path = fallbackPath, let r = path.range(of: ".app") {
            let name = URL(fileURLWithPath: String(path[..<r.lowerBound])).lastPathComponent
            if !name.isEmpty { return name }
        }
        let p = id.split(separator: ".").map(String.init)
        if p.count >= 3 {
            let third = p[2]
            if third.count >= 2 && !sharedVendorComponents.contains(third.lowercased()) { return third }
            if p.count >= 4 { return "\(p[1]) · \(p[3])" }
            return "\(p[1]) (\(third))"
        }
        return id
    }

    private static func deduplicate(_ items: [LeftoverItem]) -> [LeftoverItem] {
        var seen: Set<String> = []
        return items.filter { seen.insert($0.path).inserted }
    }

    private static func mergeRelatedGroups(_ items: [LeftoverItem]) -> [LeftoverItem] {
        var map: [String: (key: String, name: String)] = [:]
        for item in items where !item.groupKey.hasPrefix("name:") {
            let k = compactName(item.displayAppName)
            if k.count >= 4 && map[k] == nil {
                map[k] = (item.groupKey, item.displayAppName)
            }
        }
        return items.map { item in
            guard item.groupKey.hasPrefix("name:"),
                  let target = map[String(item.groupKey.dropFirst(5))] else { return item }
            return LeftoverItem(
                name: item.name, groupKey: target.key, displayAppName: target.name,
                path: item.path, category: item.category, confidence: item.confidence,
                sizeBytes: item.sizeBytes, reason: item.reason, launchLabel: item.launchLabel,
                isSelected: item.isSelected
            )
        }
    }
}

@MainActor
enum LeftoverCleaner {
    static func needsPrivilege(for items: [LeftoverItem]) -> Bool {
        let home = NSHomeDirectory()
        return items.contains { !$0.path.hasPrefix(home) }
    }

    static func remove(
        items: [LeftoverItem],
        mode: LeftoverRemovalMode,
        privilege: PrivilegeMode,
        authManager: AuthorizationManager,
        onLog: @escaping (String) -> Void
    ) async -> LeftoverCleanSummary {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        var removed: Set<String> = []
        var freed: Int64 = 0
        var skipped = 0

        let sysItems = items.filter { !$0.path.hasPrefix(home) }
        let userItems = items.filter { $0.path.hasPrefix(home) }

        if !sysItems.isEmpty {
            for item in sysItems {
                if let label = item.launchLabel {
                    _ = await Shell.runAsync("/bin/launchctl remove \(Shell.quote(label)) 2>/dev/null; true")
                }
            }
            let res = await removePrivileged(sysItems, mode: mode, privilege: privilege, authManager: authManager, onLog: onLog)
            guard res.outcome == .completed else {
                return LeftoverCleanSummary(outcome: .cancelled, removedCount: 0, skippedCount: items.count, freedBytes: 0, removedPaths: [])
            }
            removed.formUnion(res.removed)
            freed += res.freed
            skipped += res.skipped
        }

        var retryAdmin: [LeftoverItem] = []
        for item in userItems {
            if let label = item.launchLabel {
                _ = await Shell.runAsync("/bin/launchctl remove \(Shell.quote(label)) 2>/dev/null; true")
            }
            if removeDirect(path: item.path, mode: mode) {
                removed.insert(item.path)
                freed += item.sizeBytes
                onLog("  ✅ \(item.path)")
            } else if !fm.fileExists(atPath: item.path) {
                removed.insert(item.path)
            } else {
                retryAdmin.append(item)
            }
        }

        if !retryAdmin.isEmpty {
            let res = await removePrivileged(retryAdmin, mode: mode, privilege: privilege, authManager: authManager, onLog: onLog)
            removed.formUnion(res.removed)
            freed += res.freed
            skipped += res.skipped
        }

        return LeftoverCleanSummary(outcome: .completed, removedCount: removed.count, skippedCount: skipped, freedBytes: freed, removedPaths: removed)
    }

    private static func removeDirect(path: String, mode: LeftoverRemovalMode) -> Bool {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: path)
        switch mode {
        case .trash:     return (try? fm.trashItem(at: url, resultingItemURL: nil)) != nil
        case .permanent: return (try? fm.removeItem(at: url)) != nil
        }
    }

    private static func removePrivileged(
        _ items: [LeftoverItem],
        mode: LeftoverRemovalMode,
        privilege: PrivilegeMode,
        authManager: AuthorizationManager,
        onLog: @escaping (String) -> Void
    ) async -> (outcome: CleanOutcome, removed: Set<String>, freed: Int64, skipped: Int) {
        switch privilege {
        case .touchID:
            onLog("🔐 Touch ID でシステム残存ファイルの削除を認証中（\(items.count)件）…")
            let paths = items.map(\.path)
            let action: CleanerAction = (mode == .trash)
                ? .trashLeftovers(userHome: NSHomeDirectory(), uid: getuid(), paths: paths)
                : .removeLeftovers(paths)

            do {
                _ = try await CleanerHelper.shared.run(action, reason: "アンインストール済みアプリの残存ファイルを整理します")
                onLog("✅ Touch ID 認証OK（パスワード不要）")
            } catch CleanerError.cancelled {
                return (.cancelled, [], 0, items.count)
            } catch CleanerError.notInstalled {
                return await removeWithPassword(items, mode: mode, authManager: authManager, onLog: onLog)
            } catch {
                onLog("❌ ヘルパーエラー: \(error.localizedDescription)")
                return (.completed, [], 0, items.count)
            }
            let v = verify(items, onLog: onLog)
            return (.completed, v.0, v.1, v.2)

        case .password:
            return await removeWithPassword(items, mode: mode, authManager: authManager, onLog: onLog)
        }
    }

    private static func removeWithPassword(
        _ items: [LeftoverItem],
        mode: LeftoverRemovalMode,
        authManager: AuthorizationManager,
        onLog: @escaping (String) -> Void
    ) async -> (outcome: CleanOutcome, removed: Set<String>, freed: Int64, skipped: Int) {
        let paths = items.map(\.path)
        let cmd: String
        switch mode {
        case .permanent:
            cmd = paths.map { "/bin/rm -rf \(Shell.quote($0))" }.joined(separator: "; ") + "; true"
        case .trash:
            let trash = NSHomeDirectory() + "/.Trash"
            let uid = getuid()
            let stamp = Int(Date().timeIntervalSince1970)
            cmd = paths.enumerated().map { idx, p in
                let dest = "\(trash)/\(stamp)_\(idx)_\((p as NSString).lastPathComponent)"
                return "/bin/mv \(Shell.quote(p)) \(Shell.quote(dest)) && /usr/sbin/chown -R \(uid) \(Shell.quote(dest))"
            }.joined(separator: "; ") + "; true"
        }

        do {
            _ = try await authManager.runPrivilegedShell(cmd)
        } catch AuthError.userCancelled {
            return (.cancelled, [], 0, items.count)
        } catch {
            onLog("❌ 管理者エラー: \(error.localizedDescription)")
            return (.completed, [], 0, items.count)
        }
        let v = verify(items, onLog: onLog)
        return (.completed, v.0, v.1, v.2)
    }

    private static func verify(_ items: [LeftoverItem], onLog: @escaping (String) -> Void) -> (Set<String>, Int64, Int) {
        let fm = FileManager.default
        var removed: Set<String> = []
        var freed: Int64 = 0
        var skipped = 0
        for item in items {
            if fm.fileExists(atPath: item.path) {
                skipped += 1
                onLog("  ⚠️ スキップ: \(item.path)")
            } else {
                removed.insert(item.path)
                freed += item.sizeBytes
                onLog("  ✅ \(item.path)")
            }
        }
        return (removed, freed, skipped)
    }
}
