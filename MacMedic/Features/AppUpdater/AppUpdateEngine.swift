import Foundation
import AppKit
import CryptoKit

nonisolated enum UpdateSource: String, Sendable {
    case sparkle  = "Sparkle"
    case electron = "Electron"
    case homebrew = "Homebrew"
}

nonisolated struct UpdatableApp: Identifiable, Sendable {
    var id: String { path }
    let name: String
    let bundleID: String
    let path: String
    let shortVersion: String
    let buildVersion: String
    let source: UpdateSource
    let feed: String
    let publicEDKey: String?
}

nonisolated struct AvailableUpdate: Identifiable, Sendable {
    var id: String { app.path }
    let app: UpdatableApp
    let newVersion: String
    let downloadURL: String
    let edSignature: String?
    let sha512: String?
    let releaseNotesURL: String?
    let sizeBytes: Int64
}

nonisolated enum UpdateError: LocalizedError {
    case downloadFailed
    case signatureMismatch
    case untrusted
    case unsupportedArchive
    case appNotFoundInArchive
    case appBusy
    case replaceFailed(String)
    case brewFailed(String)

    var errorDescription: String? {
        switch self {
        case .downloadFailed:       return "ダウンロードに失敗しました"
        case .signatureMismatch:    return "署名検証に失敗しました（改ざん防止のため中止）"
        case .untrusted:            return "開発元の署名（Team ID）を確認できないため中止しました"
        case .unsupportedArchive:   return "対応していないアーカイブ形式です"
        case .appNotFoundInArchive: return "アーカイブ内にアプリが見つかりません"
        case .appBusy:              return "アプリが終了できなかったため中止しました"
        case .replaceFailed(let m): return "アプリの置き換えに失敗: \(m)"
        case .brewFailed(let m):    return "Homebrew での更新に失敗: \(m)"
        }
    }
}

nonisolated enum UpdateUtil {
    static let userAgent = "MacMedic/3.0 Sparkle/2.6"

    static var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    static var isAppleSilicon: Bool {
        var val: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &val, &size, nil, 0) == 0 && val == 1
    }

    static var brewPath: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func makeWorkDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMedicUpdate-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func fetch(_ url: String, to dest: URL, timeout: Int) async -> Bool {
        let limit = timeout > 0 ? "--max-time \(timeout)" : ""
        let safeURL = url.replacingOccurrences(of: " ", with: "%20")
        let cmd = "/usr/bin/curl -fsSL --connect-timeout 20 --retry 2 \(limit) -A \(Shell.quote(userAgent)) -o \(Shell.quote(dest.path)) \(Shell.quote(safeURL))"
        let res = await Shell.runAsync(cmd)
        return res.succeeded && FileManager.default.fileExists(atPath: dest.path)
    }
}

nonisolated enum VersionComparator {
    private enum Token {
        case number(Int)
        case text(String)
    }

    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let ta = tokens(a)
        let tb = tokens(b)
        for (x, y) in zip(ta, tb) {
            let r = compareToken(x, y)
            if r != .orderedSame { return r }
        }
        if ta.count == tb.count { return .orderedSame }
        let longerIsA = ta.count > tb.count
        let next = longerIsA ? ta[tb.count] : tb[ta.count]
        let longerIsBigger: Bool
        if case .number = next { longerIsBigger = true } else { longerIsBigger = false }
        return (longerIsA == longerIsBigger) ? .orderedDescending : .orderedAscending
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) == .orderedDescending
    }

    private static func compareToken(_ x: Token, _ y: Token) -> ComparisonResult {
        switch (x, y) {
        case let (.number(a), .number(b)):
            return a == b ? .orderedSame : (a > b ? .orderedDescending : .orderedAscending)
        case let (.text(a), .text(b)):
            return a.compare(b, options: .caseInsensitive)
        case (.number, .text):
            return .orderedDescending
        case (.text, .number):
            return .orderedAscending
        }
    }

    private static func tokens(_ raw: String) -> [Token] {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        var out: [Token] = []
        var buf = ""
        var bufDigit = false

        func flush() {
            guard !buf.isEmpty else { return }
            out.append(bufDigit ? .number(Int(buf.prefix(18)) ?? 0) : .text(buf))
            buf = ""
        }

        for ch in s {
            guard ch.isLetter || ch.isNumber else { flush(); continue }
            if !buf.isEmpty && ch.isNumber != bufDigit { flush() }
            bufDigit = ch.isNumber
            buf.append(ch)
        }
        flush()
        return out
    }
}

nonisolated enum AppDiscovery {
    struct Result: Sendable {
        let apps: [UpdatableApp]
        let unsupported: [String]
    }

    static func scan(casks: [String: String]) -> Result {
        var apps: [UpdatableApp] = []
        var unsupported: [String] = []

        for url in bundles() {
            guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                  let bid = info["CFBundleIdentifier"] as? String, !bid.isEmpty else { continue }

            if bid.hasPrefix("com.apple.") || bid == Bundle.main.bundleIdentifier { continue }
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path) {
                continue
            }

            let name = (info["CFBundleDisplayName"] as? String)
                ?? (info["CFBundleName"] as? String)
                ?? url.deletingPathExtension().lastPathComponent
            let short = info["CFBundleShortVersionString"] as? String ?? "0"
            let build = info["CFBundleVersion"] as? String ?? short

            if let feed = info["SUFeedURL"] as? String, feed.hasPrefix("http") {
                apps.append(UpdatableApp(name: name, bundleID: bid, path: url.path, shortVersion: short, buildVersion: build, source: .sparkle, feed: feed, publicEDKey: info["SUPublicEDKey"] as? String))
                continue
            }

            let yml = url.appendingPathComponent("Contents/Resources/app-update.yml")
            if FileManager.default.fileExists(atPath: yml.path) {
                apps.append(UpdatableApp(name: name, bundleID: bid, path: url.path, shortVersion: short, buildVersion: build, source: .electron, feed: yml.path, publicEDKey: nil))
                continue
            }

            if let token = casks[url.lastPathComponent] {
                apps.append(UpdatableApp(name: name, bundleID: bid, path: url.path, shortVersion: short, buildVersion: build, source: .homebrew, feed: token, publicEDKey: nil))
                continue
            }

            unsupported.append(name)
        }

        return Result(
            apps: apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending },
            unsupported: unsupported.sorted()
        )
    }

    private static func bundles() -> [URL] {
        let fm = FileManager.default
        let roots = [URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        var found: [URL] = []

        for root in roots {
            guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants, .skipsHiddenFiles]) else { continue }
            for case let url as URL in en {
                if url.pathExtension.lowercased() == "app" {
                    found.append(url)
                    en.skipDescendants()
                    continue
                }
                if en.level >= 3 { en.skipDescendants() }
            }
        }
        return found
    }
}

nonisolated enum HomebrewBridge {
    private static func run(_ args: String) async -> ShellResult? {
        guard let brew = UpdateUtil.brewPath else { return nil }
        let env = "HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_INSTALL_CLEANUP=1"
        return await Shell.runAsync("\(env) \(Shell.quote(brew)) \(args)")
    }

    static func installedCasks() async -> [String: String] {
        guard let res = await run("info --cask --json=v2 --installed 2>/dev/null"), res.succeeded,
              let data = res.output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = json["casks"] as? [[String: Any]] else { return [:] }

        var map: [String: String] = [:]
        for cask in casks {
            guard let token = cask["token"] as? String,
                  let artifacts = cask["artifacts"] as? [[String: Any]] else { continue }
            for art in artifacts {
                guard let apps = art["app"] as? [Any] else { continue }
                for val in apps {
                    if let s = val as? String, s.hasSuffix(".app") {
                        map[(s as NSString).lastPathComponent] = token
                    } else if let d = val as? [String: Any], let t = d["target"] as? String {
                        map[(t as NSString).lastPathComponent] = token
                    }
                }
            }
        }
        return map
    }

    static func outdated() async -> [String: String] {
        _ = await run("update --quiet 2>&1 | tail -n 5")
        guard let res = await run("outdated --cask --greedy --json=v2 2>/dev/null"),
              let data = res.output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = json["casks"] as? [[String: Any]] else { return [:] }

        var map: [String: String] = [:]
        for cask in casks {
            guard let token = cask["name"] as? String else { continue }
            map[token] = cask["current_version"] as? String ?? "最新版"
        }
        return map
    }

    static func upgrade(_ token: String) async throws {
        guard let res = await run("upgrade --cask --greedy \(Shell.quote(token)) 2>&1 | tail -n 20; exit ${pipestatus[1]}") else {
            throw UpdateError.brewFailed("Homebrew が見つかりません")
        }
        guard res.succeeded else {
            let last = res.output.split(separator: "\n").last.map(String.init) ?? "不明なエラー"
            throw UpdateError.brewFailed(last)
        }
    }
}

nonisolated final class AppcastParser: NSObject, XMLParserDelegate {
    struct Item {
        var version: String?
        var shortVersion: String?
        var minSystem: String?
        var maxSystem: String?
        var channel: String?
        var hardware: String?
        var releaseNotes: String?
        var url: String?
        var edSignature: String?
        var length: Int64 = 0
        var os: String?
    }

    private(set) var items: [Item] = []
    private var current: Item?
    private var text = ""
    private var deltaDepth = 0

    static func parse(_ data: Data) -> [Item] {
        let d = AppcastParser()
        let p = XMLParser(data: data)
        p.delegate = d
        p.parse()
        return d.items
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName qName: String?, attributes attrs: [String: String] = [:]) {
        text = ""
        if name == "item" { current = Item(); return }
        if name == "sparkle:deltas" { deltaDepth += 1; return }
        guard name == "enclosure", deltaDepth == 0, var item = current else { return }
        item.url = attrs["url"]
        item.edSignature = attrs["sparkle:edSignature"]
        item.length = Int64(attrs["length"] ?? "") ?? 0
        item.os = attrs["sparkle:os"]
        if let v = attrs["sparkle:version"] { item.version = v }
        if let v = attrs["sparkle:shortVersionString"] { item.shortVersion = v }
        current = item
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
        let val = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        if name == "sparkle:deltas" { deltaDepth = max(0, deltaDepth - 1); return }
        if name == "item" {
            if let item = current { items.append(item) }
            current = nil
            return
        }
        guard var item = current, !val.isEmpty else { return }
        switch name {
        case "sparkle:version":              item.version = item.version ?? val
        case "sparkle:shortVersionString":   item.shortVersion = item.shortVersion ?? val
        case "sparkle:minimumSystemVersion": item.minSystem = val
        case "sparkle:maximumSystemVersion": item.maxSystem = val
        case "sparkle:channel":              item.channel = val
        case "sparkle:hardwareRequirements": item.hardware = val
        case "sparkle:releaseNotesLink":     item.releaseNotes = val
        default: return
        }
        current = item
    }
}

nonisolated enum UpdateChecker {
    static func check(_ app: UpdatableApp) async -> AvailableUpdate? {
        switch app.source {
        case .sparkle:  return await checkSparkle(app)
        case .electron: return await checkElectron(app)
        case .homebrew: return nil
        }
    }

    private static func checkSparkle(_ app: UpdatableApp) async -> AvailableUpdate? {
        let dir = UpdateUtil.makeWorkDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("appcast.xml")
        guard await UpdateUtil.fetch(app.feed, to: file, timeout: 20),
              let data = try? Data(contentsOf: file) else { return nil }

        let candidates = AppcastParser.parse(data).filter(isInstallable)
        guard let best = candidates.max(by: { VersionComparator.compare(itemVer($0), itemVer($1)) == .orderedAscending }),
              let url = best.url else { return nil }

        let newer = (best.version != nil)
            ? VersionComparator.isNewer(itemVer(best), than: app.buildVersion)
            : VersionComparator.isNewer(itemVer(best), than: app.shortVersion)
        guard newer else { return nil }

        return AvailableUpdate(
            app: app,
            newVersion: best.shortVersion ?? best.version ?? "?",
            downloadURL: url,
            edSignature: best.edSignature,
            sha512: nil,
            releaseNotesURL: best.releaseNotes,
            sizeBytes: best.length
        )
    }

    private static func itemVer(_ item: AppcastParser.Item) -> String {
        item.version ?? item.shortVersion ?? "0"
    }

    private static func isInstallable(_ item: AppcastParser.Item) -> Bool {
        guard item.url != nil, item.channel == nil else { return false }
        if let os = item.os, os.lowercased() != "macos" { return false }
        if let min = item.minSystem, VersionComparator.isNewer(min, than: UpdateUtil.osVersion) { return false }
        if let max = item.maxSystem, VersionComparator.isNewer(UpdateUtil.osVersion, than: max) { return false }
        if let hw = item.hardware, hw.contains("arm64"), !UpdateUtil.isAppleSilicon { return false }
        return true
    }

    private struct ElectronFile {
        var url: String
        var sha512: String?
        var size: Int64 = 0
    }

    private static func checkElectron(_ app: UpdatableApp) async -> AvailableUpdate? {
        guard let config = try? String(contentsOfFile: app.feed, encoding: .utf8),
              let base = electronBase(simpleYAML(config)) else { return nil }

        let dir = UpdateUtil.makeWorkDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ymlFile = dir.appendingPathComponent("latest-mac.yml")
        guard await UpdateUtil.fetch(base + "latest-mac.yml", to: ymlFile, timeout: 20),
              let yml = try? String(contentsOf: ymlFile, encoding: .utf8) else { return nil }

        let (ver, files) = parseLatestYML(yml)
        guard let ver, VersionComparator.isNewer(ver, than: app.shortVersion),
              let chosen = pickElectronFile(files) else { return nil }

        let url = chosen.url.hasPrefix("http") ? chosen.url : base + chosen.url
        return AvailableUpdate(app: app, newVersion: ver, downloadURL: url, edSignature: nil, sha512: chosen.sha512, releaseNotesURL: nil, sizeBytes: chosen.size)
    }

    private static func electronBase(_ conf: [String: String]) -> String? {
        switch conf["provider"] {
        case "github":
            guard let owner = conf["owner"], let repo = conf["repo"] else { return nil }
            return "https://github.com/\(owner)/\(repo)/releases/latest/download/"
        case "generic":
            guard var url = conf["url"], url.hasPrefix("http") else { return nil }
            if !url.hasSuffix("/") { url += "/" }
            return url
        default:
            return nil
        }
    }

    private static func pickElectronFile(_ files: [ElectronFile]) -> ElectronFile? {
        let zips = files.filter { $0.url.hasSuffix(".zip") }
        let pool = zips.isEmpty ? files.filter { $0.url.hasSuffix(".dmg") } : zips
        guard !pool.isEmpty else { return nil }
        let arm = pool.first { $0.url.contains("arm64") }
        let univ = pool.first { $0.url.contains("universal") }
        let intel = pool.first { !$0.url.contains("arm64") && !$0.url.contains("universal") }
        return UpdateUtil.isAppleSilicon ? (arm ?? univ ?? intel) : (intel ?? univ)
    }

    private static func simpleYAML(_ text: String) -> [String: String] {
        var map: [String: String] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix(" ") && !line.hasPrefix("-") {
            guard let idx = line.firstIndex(of: ":") else { continue }
            map[line[..<idx].trimmingCharacters(in: .whitespaces)] = unquote(String(line[line.index(after: idx)...]))
        }
        return map
    }

    private static func parseLatestYML(_ text: String) -> (String?, [ElectronFile]) {
        var ver: String?
        var files: [ElectronFile] = []
        for raw in text.split(separator: "\n") {
            let line = String(raw)
            let t = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("version:") { ver = unquote(String(line.dropFirst(8))); continue }
            if t.hasPrefix("- url:") { files.append(ElectronFile(url: unquote(String(t.dropFirst(6))))); continue }
            guard line.hasPrefix(" "), !files.isEmpty else { continue }
            if t.hasPrefix("sha512:") { files[files.count - 1].sha512 = unquote(String(t.dropFirst(7))) }
            else if t.hasPrefix("size:") { files[files.count - 1].size = Int64(unquote(String(t.dropFirst(5)))) ?? 0 }
        }
        return (ver, files)
    }

    private static func unquote(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
    }
}

nonisolated enum IntegrityCheck {
    static func verifyEdDSA(file: URL, signature: String, publicKey: String) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            guard let keyData = Data(base64Encoded: publicKey),
                  let sig = Data(base64Encoded: signature),
                  let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
                  let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
            return key.isValidSignature(sig, for: data)
        }.value
    }

    static func verifySHA512(file: URL, expected: String) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
            return Data(SHA512.hash(data: data)).base64EncodedString() == expected
        }.value
    }

    static func teamID(_ path: String) async -> String? {
        let res = await Shell.runAsync("/usr/bin/codesign -dv --verbose=2 \(Shell.quote(path)) 2>&1")
        let pfx = "TeamIdentifier="
        guard let line = res.output.split(separator: "\n").first(where: { $0.hasPrefix(pfx) }) else { return nil }
        let val = String(line.dropFirst(pfx.count))
        return val == "not set" ? nil : val
    }

    static func isSignatureValid(_ path: String) async -> Bool {
        _ = await Shell.runAsync("/usr/bin/xattr -cr \(Shell.quote(path)) 2>/dev/null")
        return await Shell.runAsync("/usr/bin/codesign --verify --deep \(Shell.quote(path)) >/dev/null 2>&1").succeeded
    }

    static func isPackageSigned(_ path: String) async -> Bool {
        let res = await Shell.runAsync("/usr/sbin/pkgutil --check-signature \(Shell.quote(path)) 2>&1")
        return res.succeeded && !res.output.contains("no signature")
    }
}

enum RunningAppPolicy {
    case quitAndRelaunch
    case skipIfRunning
}

enum UpdateOutcome {
    case installed
    case skippedRunning
}

@MainActor
struct UpdateInstaller {
    let update: AvailableUpdate
    let policy: RunningAppPolicy
    let progress: (String) -> Void

    private var app: UpdatableApp { update.app }

    func run() async throws -> UpdateOutcome {
        let running = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == app.path }
        if !running.isEmpty && policy == .skipIfRunning { return .skippedRunning }

        if app.source == .homebrew {
            try await quit(running)
            progress("Homebrew でアップデート中…")
            try await HomebrewBridge.upgrade(app.feed)
            relaunchIfNeeded(running)
            return .installed
        }

        let work = UpdateUtil.makeWorkDir()
        defer { try? FileManager.default.removeItem(at: work) }

        let file = try await download(into: work)
        let verified = try await verifyDownload(file)
        progress("展開中…")
        let payload = try await extract(file, into: work)

        try await quit(running)

        switch payload {
        case .app(let newApp):
            try await checkTrust(newApp: newApp, downloadVerified: verified)
            progress("インストール中…")
            try await replace(with: newApp)
        case .package(let pkg, let mount):
            try await installPackage(pkg)
            if let mount { await detach(mount) }
        }

        relaunchIfNeeded(running)
        return .installed
    }

    private func download(into work: URL) async throws -> URL {
        let sz = update.sizeBytes > 0 ? "（\(update.sizeBytes.humanReadable)）" : ""
        progress("ダウンロード中…\(sz)")
        let name = URL(string: update.downloadURL)?.lastPathComponent ?? "update.bin"
        let dest = work.appendingPathComponent(name.isEmpty ? "update.bin" : name)
        guard await UpdateUtil.fetch(update.downloadURL, to: dest, timeout: 0) else { throw UpdateError.downloadFailed }
        return dest
    }

    private func verifyDownload(_ file: URL) async throws -> Bool {
        progress("暗号署名を検証中…")
        if let sig = update.edSignature, let key = app.publicEDKey {
            guard await IntegrityCheck.verifyEdDSA(file: file, signature: sig, publicKey: key) else {
                throw UpdateError.signatureMismatch
            }
            return true
        }
        if let sha = update.sha512 {
            guard await IntegrityCheck.verifySHA512(file: file, expected: sha) else {
                throw UpdateError.signatureMismatch
            }
            return true
        }
        return false
    }

    private enum Payload {
        case app(URL)
        case package(URL, mount: URL?)
    }

    private func extract(_ file: URL, into work: URL) async throws -> Payload {
        let out = work.appendingPathComponent("extracted")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let q = Shell.quote

        switch archiveKind(file) {
        case .zip:
            guard await Shell.runAsync("/usr/bin/ditto -x -k \(q(file.path)) \(q(out.path))").succeeded else {
                throw UpdateError.unsupportedArchive
            }
            return try findPayload(in: out, mount: nil)
        case .tar:
            guard await Shell.runAsync("/usr/bin/tar -xf \(q(file.path)) -C \(q(out.path))").succeeded else {
                throw UpdateError.unsupportedArchive
            }
            return try findPayload(in: out, mount: nil)
        case .pkg:
            return .package(file, mount: nil)
        case .dmg:
            let mount = work.appendingPathComponent("mnt")
            let cmd = "echo Y | /usr/bin/hdiutil attach -nobrowse -noautoopen -readonly -mountpoint \(q(mount.path)) \(q(file.path)) >/dev/null 2>&1"
            guard await Shell.runAsync(cmd).succeeded else { throw UpdateError.unsupportedArchive }
            do {
                let found = try findPayload(in: mount, mount: mount)
                guard case .app(let inDMG) = found else { return found }
                let copy = out.appendingPathComponent(inDMG.lastPathComponent)
                let ok = await Shell.runAsync("/usr/bin/ditto \(q(inDMG.path)) \(q(copy.path))").succeeded
                await detach(mount)
                guard ok else { throw UpdateError.unsupportedArchive }
                return .app(copy)
            } catch {
                await detach(mount)
                throw error
            }
        }
    }

    private enum ArchiveKind { case zip, tar, pkg, dmg }

    private func archiveKind(_ file: URL) -> ArchiveKind {
        guard let h = try? FileHandle(forReadingFrom: file) else { return .dmg }
        defer { try? h.close() }
        let head = [UInt8](h.readData(ofLength: 6))
        guard head.count >= 4 else { return .dmg }
        if head[0] == 0x50 && head[1] == 0x4B { return .zip }
        if head[0] == 0x78 && head[1] == 0x61 && head[2] == 0x72 && head[3] == 0x21 { return .pkg }
        if (head[0] == 0x1F && head[1] == 0x8B) || (head[0] == 0x42 && head[1] == 0x5A) || (head[0] == 0xFD && head[1] == 0x37) {
            return .tar
        }
        return .dmg
    }

    private func findPayload(in dir: URL, mount: URL?) throws -> Payload {
        guard let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil, options: [.skipsPackageDescendants, .skipsHiddenFiles]) else {
            throw UpdateError.appNotFoundInArchive
        }
        var pkg: URL?
        for case let url as URL in en {
            if en.level > 3 { en.skipDescendants(); continue }
            if url.pathExtension == "pkg" || url.pathExtension == "mpkg" { pkg = pkg ?? url; continue }
            guard url.pathExtension == "app" else { continue }
            let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
            if info?["CFBundleIdentifier"] as? String == app.bundleID { return .app(url) }
        }
        if let pkg { return .package(pkg, mount: mount) }
        throw UpdateError.appNotFoundInArchive
    }

    private func checkTrust(newApp: URL, downloadVerified: Bool) async throws {
        guard let oldTeam = await IntegrityCheck.teamID(app.path) else {
            if downloadVerified { return }
            throw UpdateError.untrusted
        }
        guard await IntegrityCheck.isSignatureValid(newApp.path),
              await IntegrityCheck.teamID(newApp.path) == oldTeam else {
            throw UpdateError.untrusted
        }
    }

    private func replace(with newApp: URL) async throws {
        let q = Shell.quote
        let old = app.path
        let script = """
        OLD=\(q(old)); NEW=\(q(newApp.path)); BAK="$OLD.macmedic-old"; \
        /bin/rm -rf "$BAK"; /bin/mv "$OLD" "$BAK" || exit 1; \
        if /usr/bin/ditto "$NEW" "$OLD"; then /bin/rm -rf "$BAK"; \
        else /bin/rm -rf "$OLD"; /bin/mv "$BAK" "$OLD"; exit 1; fi; \
        /usr/bin/xattr -dr com.apple.quarantine "$OLD" 2>/dev/null; true
        """
        if await Shell.runAsync("/bin/sh -c \(q(script))").succeeded { return }

        progress("管理者権限でインストール中…")
        let ownerFix = old.hasPrefix(NSHomeDirectory())
            ? "/usr/sbin/chown -R \(getuid()):staff \(q(old)); true"
            : "true"

        do {
            _ = try await AuthorizationManager.shared.runPrivilegedShell(script + "; " + ownerFix)
        } catch {
            throw UpdateError.replaceFailed(error.localizedDescription)
        }
    }

    private func installPackage(_ pkg: URL) async throws {
        guard await IntegrityCheck.isPackageSigned(pkg.path) else { throw UpdateError.untrusted }
        progress("インストーラーを実行中…")
        do {
            _ = try await AuthorizationManager.shared.runPrivilegedShell("/usr/sbin/installer -pkg \(Shell.quote(pkg.path)) -target /")
        } catch {
            throw UpdateError.replaceFailed(error.localizedDescription)
        }
    }

    private func detach(_ mount: URL) async {
        _ = await Shell.runAsync("/usr/bin/hdiutil detach \(Shell.quote(mount.path)) -force >/dev/null 2>&1")
    }

    private func quit(_ running: [NSRunningApplication]) async throws {
        guard !running.isEmpty else { return }
        progress("\(app.name) を終了しています…")
        running.forEach { $0.terminate() }
        for _ in 0..<50 {
            if running.allSatisfy(\.isTerminated) { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        throw UpdateError.appBusy
    }

    private func relaunchIfNeeded(_ running: [NSRunningApplication]) {
        guard !running.isEmpty else { return }
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: NSWorkspace.OpenConfiguration())
    }
}
