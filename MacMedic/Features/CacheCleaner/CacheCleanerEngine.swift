import Foundation
import Darwin

enum CacheTargetScope: Sendable {
    case userContents
    case userFilteredCaches
    case systemContents
}

struct CacheTargetPath: Sendable {
    let path: String
    let scope: CacheTargetScope
}

struct CacheCategoryItem: Identifiable, Sendable {
    let id: String
    let name: String
    let subtitle: String
    let icon: String
    let accentHex: String
    let targets: [CacheTargetPath]
    var sizeBytes: Int64
    var isScanning: Bool
    var isSelected: Bool
}

enum CacheCleanOutcome: Sendable {
    case completed
    case cancelled
}

struct CategoryCleanStats: Sendable {
    let categoryName: String
    let deletedItems: Int
    let inUseSkipped: Int
    let freedBytes: Int64
}

struct CacheCleanReport: Sendable {
    let outcome: CacheCleanOutcome
    let totalDeletedItems: Int
    let totalSkippedItems: Int
    let totalFreedBytes: Int64
    let details: [CategoryCleanStats]
}

// MARK: - High-Speed Native Cache Scanner & Deep Cleaner

nonisolated enum CacheCleanerEngine {
    /// `~/Library/Caches` 直下のうち「ブラウザキャッシュ」「パッケージキャッシュ」等で個別計上するもの（二重計上防止）
    private static let separatedCacheSubdirs: Set<String> = [
        "com.apple.safari",
        "google",
        "firefox",
        "org.mozilla.firefox",
        "com.brave.browser",
        "com.microsoft.edgemac",
        "company.thebrowser.browser",
        "com.vivaldi.vivaldi",
        "homebrew",
        "pip",
        "org.swift.swiftpm",
    ]

    /// OS稼働ソケットやシステム設定同期用の重要保護エントリ
    private static let protectedEntryNames: Set<String> = [
        ".ds_store",
        ".localized",
        "cloudkit",
        "familycircle",
        "com.apple.homed",
        "com.apple.bird",
        "com.apple.containermanagerd",
        "com.apple.finder",
    ]

    static func defaultCategories() -> [CacheCategoryItem] {
        let home = NSHomeDirectory()
        var tempTargets: [CacheTargetPath] = [
            CacheTargetPath(path: DarwinPaths.userTempDir, scope: .userContents),
        ]
        if let darwinCache = DarwinPaths.userCacheDir {
            tempTargets.append(CacheTargetPath(path: darwinCache, scope: .userContents))
        }
        tempTargets += [
            CacheTargetPath(path: "/private/tmp", scope: .systemContents),
            CacheTargetPath(path: "/private/var/tmp", scope: .systemContents),
        ]

        var trashTargets: [CacheTargetPath] = [
            CacheTargetPath(path: "\(home)/.Trash", scope: .userContents),
        ]
        let uid = getuid()
        if let vols = try? FileManager.default.contentsOfDirectory(atPath: "/Volumes") {
            for vol in vols where vol != "Macintosh HD" {
                let extTrash = "/Volumes/\(vol)/.Trashes/\(uid)"
                if FileManager.default.fileExists(atPath: extTrash) {
                    trashTargets.append(CacheTargetPath(path: extTrash, scope: .userContents))
                }
            }
        }

        return [
            CacheCategoryItem(
                id: "temp_files",
                name: "一時ファイル (TMP / Darwin Cache)",
                subtitle: "$TMPDIR・Darwin一時キャッシュ・/private/tmp",
                icon: "bolt.horizontal.circle.fill",
                accentHex: "amber",
                targets: deduplicateTargets(tempTargets),
                sizeBytes: 0,
                isScanning: false,
                isSelected: true
            ),
            CacheCategoryItem(
                id: "user_app_caches",
                name: "ユーザーアプリキャッシュ",
                subtitle: "~/Library/Caches 内の各アプリケーションキャッシュ",
                icon: "square.stack.3d.up.fill",
                accentHex: "blue",
                targets: [
                    CacheTargetPath(path: "\(home)/Library/Caches", scope: .userFilteredCaches),
                ],
                sizeBytes: 0,
                isScanning: false,
                isSelected: true
            ),
            CacheCategoryItem(
                id: "browser_caches",
                name: "ブラウザキャッシュ",
                subtitle: "Safari・Chrome・Arc・Brave・Edge・Firefox の高速化キャッシュ",
                icon: "globe.asia.australia.fill",
                accentHex: "cyan",
                targets: [
                    CacheTargetPath(path: "\(home)/Library/Caches/com.apple.Safari", scope: .userContents),
                    CacheTargetPath(path: "\(home)/Library/Caches/Google/Chrome", scope: .userContents),
                    CacheTargetPath(path: "\(home)/Library/Application Support/Google/Chrome/Default/Cache", scope: .userContents),
                    CacheTargetPath(path: "\(home)/Library/Application Support/Google/Chrome/Default/Code Cache", scope: .userContents),
                    CacheTargetPath(path: "\(home)/Library/Application Support/Google/Chrome/Default/GPUCache", scope: .userContents),
                    CacheTargetPath(path: "\(home)/Library/Caches/Company.thebrowser.Browser", scope: .userContents),
                    CacheTargetPath(path: "\(home)/Library/Caches/BraveSoftware/Brave-Browser", scope: .userContents),
                    CacheTargetPath(path: "\(home)/Library/Caches/com.microsoft.edgemac", scope: .userContents),
                    CacheTargetPath(path: "\(home)/Library/Caches/Firefox", scope: .userContents),
                ],
                sizeBytes: 0,
                isScanning: false,
                isSelected: true
            ),
            CacheCategoryItem(
                id: "system_caches",
                name: "システムキャッシュ",
                subtitle: "/Library/Caches 内の共通キャッシュ（Touch ID対応）",
                icon: "gearshape.2.fill",
                accentHex: "teal",
                targets: [
                    CacheTargetPath(path: "/Library/Caches", scope: .systemContents),
                ],
                sizeBytes: 0,
                isScanning: false,
                isSelected: true
            ),
            CacheCategoryItem(
                id: "logs_diagnostics",
                name: "ログ＆診断クラッシュレポート",
                subtitle: "~/Library/Logs・/Library/Logs・DiagnosticReports",
                icon: "doc.text.magnifyingglass",
                accentHex: "orange",
                targets: [
                    CacheTargetPath(path: "\(home)/Library/Logs", scope: .userContents),
                    CacheTargetPath(path: "\(home)/Library/Application Support/CrashReporter", scope: .userContents),
                    CacheTargetPath(path: "/Library/Logs", scope: .systemContents),
                    CacheTargetPath(path: "/Library/Logs/DiagnosticReports", scope: .systemContents),
                ],
                sizeBytes: 0,
                isScanning: false,
                isSelected: true
            ),
            CacheCategoryItem(
                id: "xcode_dev",
                name: "Xcode・開発ビルドキャッシュ",
                subtitle: "DerivedData・CoreSimulator キャッシュ・SwiftPM",
                icon: "hammer.circle.fill",
                accentHex: "indigo",
                targets: [
                    CacheTargetPath(path: "\(home)/Library/Developer/Xcode/DerivedData", scope: .userContents),
                    CacheTargetPath(path: "\(home)/Library/Developer/CoreSimulator/Caches", scope: .userContents),
                    CacheTargetPath(path: "\(home)/Library/Caches/org.swift.swiftpm", scope: .userContents),
                ],
                sizeBytes: 0,
                isScanning: false,
                isSelected: true
            ),
            CacheCategoryItem(
                id: "pkg_managers",
                name: "パッケージキャッシュ (Homebrew / npm / pip)",
                subtitle: "ダウンロード済みボトルやビルドアーカイブのキャッシュ",
                icon: "shippingbox.circle.fill",
                accentHex: "brown",
                targets: [
                    CacheTargetPath(path: "\(home)/Library/Caches/Homebrew", scope: .userContents),
                    CacheTargetPath(path: "/opt/homebrew/var/cache", scope: .systemContents),
                    CacheTargetPath(path: "/usr/local/var/cache", scope: .systemContents),
                    CacheTargetPath(path: "\(home)/.npm/_cacache", scope: .userContents),
                    CacheTargetPath(path: "\(home)/Library/Caches/pip", scope: .userContents),
                ],
                sizeBytes: 0,
                isScanning: false,
                isSelected: true
            ),
            CacheCategoryItem(
                id: "trash_bins",
                name: "ゴミ箱 (内蔵＆外部ボリューム)",
                subtitle: "~/.Trash および接続中ドライブのゴミ箱",
                icon: "trash.circle.fill",
                accentHex: "red",
                targets: deduplicateTargets(trashTargets),
                sizeBytes: 0,
                isScanning: false,
                isSelected: false
            ),
        ]
    }

    private static func deduplicateTargets(_ list: [CacheTargetPath]) -> [CacheTargetPath] {
        var seen: Set<String> = []
        return list.filter { target in
            let std = (target.path as NSString).standardizingPath
            return seen.insert(std).inserted
        }
    }

    // MARK: - Fast Native Size Measurement

    static func measureCategory(_ category: CacheCategoryItem) async -> Int64 {
        await Task.detached(priority: .userInitiated) {
            var sum: Int64 = 0
            for target in category.targets {
                sum += measureTarget(target)
            }
            return sum
        }.value
    }

    static func quickEstimateBytes() async -> Int64 {
        await Task.detached(priority: .utility) {
            let home = NSHomeDirectory()
            var targets: [CacheTargetPath] = [
                CacheTargetPath(path: DarwinPaths.userTempDir, scope: .userContents),
                CacheTargetPath(path: "\(home)/Library/Caches", scope: .userContents),
                CacheTargetPath(path: "/private/tmp", scope: .systemContents),
            ]
            if let dc = DarwinPaths.userCacheDir {
                targets.append(CacheTargetPath(path: dc, scope: .userContents))
            }
            return deduplicateTargets(targets).reduce(Int64(0)) { $0 + measureTarget($1) }
        }.value
    }

    private static func measureTarget(_ target: CacheTargetPath) -> Int64 {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(atPath: target.path) else {
            return 0
        }

        var total: Int64 = 0

        for child in children {
            let lower = child.lowercased()
            if protectedEntryNames.contains(lower) { continue }
            if lower.hasPrefix("com.apple.launchd.") { continue }
            if target.scope == .userFilteredCaches && separatedCacheSubdirs.contains(lower) {
                continue
            }

            let childPath = (target.path as NSString).appendingPathComponent(child)
            total += fastEntrySize(atPath: childPath)
        }

        return total
    }

    /// シンボリックリンクを辿らずにファイル/ディレクトリの物理割当サイズを高速集計
    static func fastEntrySize(atPath path: String) -> Int64 {
        var st = stat()
        guard lstat(path, &st) == 0 else { return 0 }

        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFLNK {
            return 0
        }

        if fileType != S_IFDIR {
            return Int64(st.st_blocks) * 512
        }

        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]

        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: []
        ) else {
            return 0
        }

        var bytes: Int64 = 0
        for case let itemURL as URL in enumerator {
            guard let vals = try? itemURL.resourceValues(forKeys: keys) else { continue }
            if vals.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if vals.isDirectory == true { continue }
            bytes += Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? 0)
        }

        return bytes
    }

    // MARK: - Deep Removal Engine

    static func hasSystemTargets(_ categories: [CacheCategoryItem]) -> Bool {
        let fm = FileManager.default
        for cat in categories where cat.isSelected {
            for target in cat.targets where target.scope == .systemContents {
                if let entries = try? fm.contentsOfDirectory(atPath: target.path), !entries.isEmpty {
                    return true
                }
            }
        }
        return false
    }

    @MainActor
    static func cleanSelected(
        categories: [CacheCategoryItem],
        privilege: PrivilegeMode,
        authManager: AuthorizationManager,
        onLog: @escaping (String) -> Void
    ) async -> CacheCleanReport {
        let selected = categories.filter(\.isSelected)
        guard !selected.isEmpty else {
            return CacheCleanReport(outcome: .completed, totalDeletedItems: 0, totalSkippedItems: 0, totalFreedBytes: 0, details: [])
        }

        // ① 先にシステム領域ターゲットを抽出して一括特権処理（Touch ID 1回で完了！）
        let sysPaths = Array(Set(
            selected.flatMap(\.targets)
                .filter { $0.scope == .systemContents && FileManager.default.fileExists(atPath: $0.path) }
                .map(\.path)
        )).sorted()

        let beforeSizes: [String: Int64] = await measureMap(for: selected)

        if !sysPaths.isEmpty {
            let ok = await executeSystemClean(sysPaths, privilege: privilege, authManager: authManager, onLog: onLog)
            guard ok else {
                return CacheCleanReport(outcome: .cancelled, totalDeletedItems: 0, totalSkippedItems: 0, totalFreedBytes: 0, details: [])
            }
        }

        // ② ユーザー領域ターゲットを並列・ボトムアップ強制ロック解除付きで徹底削除
        var totalDeleted = 0
        var totalSkipped = 0
        var details: [CategoryCleanStats] = []

        for cat in selected {
            let userTargets = cat.targets.filter { $0.scope != .systemContents }
            var catDeleted = 0
            var catSkipped = 0

            if !userTargets.isEmpty {
                let res = await Task.detached(priority: .userInitiated) {
                    var del = 0
                    var skp = 0
                    for t in userTargets {
                        let r = deepCleanUserTarget(t)
                        del += r.deleted
                        skp += r.skipped
                    }
                    return (del, skp)
                }.value
                catDeleted += res.0
                catSkipped += res.1
            }

            let afterBytes = await measureCategory(cat)
            let beforeBytes = beforeSizes[cat.id] ?? cat.sizeBytes
            let freed = max(0, beforeBytes - afterBytes)

            totalDeleted += catDeleted
            totalSkipped += catSkipped
            details.append(CategoryCleanStats(
                categoryName: cat.name,
                deletedItems: catDeleted,
                inUseSkipped: catSkipped,
                freedBytes: freed
            ))

            onLog("  ✅ \(cat.name): \(freed.humanReadable) 解放（削除 \(catDeleted) 件 / 保護・使用中スキップ \(catSkipped) 件）")
        }

        let totalFreed = details.reduce(Int64(0)) { $0 + $1.freedBytes }

        return CacheCleanReport(
            outcome: .completed,
            totalDeletedItems: totalDeleted,
            totalSkippedItems: totalSkipped,
            totalFreedBytes: totalFreed,
            details: details
        )
    }

    private static func measureMap(for categories: [CacheCategoryItem]) async -> [String: Int64] {
        var map: [String: Int64] = [:]
        for cat in categories {
            map[cat.id] = cat.sizeBytes > 0 ? cat.sizeBytes : await measureCategory(cat)
        }
        return map
    }

    @MainActor
    private static func executeSystemClean(
        _ paths: [String],
        privilege: PrivilegeMode,
        authManager: AuthorizationManager,
        onLog: @escaping (String) -> Void
    ) async -> Bool {
        switch privilege {
        case .touchID:
            onLog("🔐 Touch ID でシステム領域クリーンアップを認証中…")
            do {
                let lines = try await CleanerHelper.shared.run(
                    .clean(paths),
                    reason: "システム領域の一時ファイルとキャッシュを削除します"
                )
                onLog("✅ Touch ID 認証OK（パスワード不要）")
                for line in lines where line.hasPrefix("CLEANED ") {
                    onLog("  🧹 システム整理完了: \(line.dropFirst(8))")
                }
                return true
            } catch CleanerError.cancelled {
                return false
            } catch CleanerError.notInstalled {
                onLog("⚠️ Touch ID ヘルパー未更新のため管理者パスワード認証へ切り替えます")
                return await executeSystemCleanWithPassword(paths, authManager: authManager, onLog: onLog)
            } catch {
                onLog("⚠️ システム領域の一部でエラー: \(error.localizedDescription)")
                return true
            }

        case .password:
            return await executeSystemCleanWithPassword(paths, authManager: authManager, onLog: onLog)
        }
    }

    @MainActor
    private static func executeSystemCleanWithPassword(
        _ paths: [String],
        authManager: AuthorizationManager,
        onLog: @escaping (String) -> Void
    ) async -> Bool {
        let cmds = paths.map { p -> String in
            let q = Shell.quote(p)
            return "/usr/bin/find \(q) -mindepth 1 -maxdepth 1 ! -name 'com.apple.launchd.*' -exec /usr/bin/chflags -R nouchg {} + 2>/dev/null || true; " +
                   "/usr/bin/find \(q) -mindepth 1 -maxdepth 1 ! -name 'com.apple.launchd.*' -exec /bin/chmod -R u+rwX {} + 2>/dev/null || true; " +
                   "/usr/bin/find \(q) -mindepth 1 -maxdepth 1 ! -name 'com.apple.launchd.*' -exec /bin/rm -rf {} + 2>/dev/null || true"
        }.joined(separator: "; ") + "; true"

        do {
            _ = try await authManager.runPrivilegedShell(cmds)
            paths.forEach { onLog("  🧹 システム整理完了: \($0)") }
            return true
        } catch AuthError.userCancelled {
            return false
        } catch {
            onLog("⚠️ システム領域の一部でエラー: \(error.localizedDescription)")
            return true
        }
    }

    /// 親ディレクトリ自体は残し、中のエントリをロック解除・ボトムアップで徹底削除する
    private static func deepCleanUserTarget(_ target: CacheTargetPath) -> (deleted: Int, skipped: Int) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(atPath: target.path) else {
            return (0, 0)
        }

        var deleted = 0
        var skipped = 0

        for child in children {
            let lower = child.lowercased()
            if protectedEntryNames.contains(lower) { continue }
            if lower.hasPrefix("com.apple.launchd.") { continue }
            if target.scope == .userFilteredCaches && separatedCacheSubdirs.contains(lower) {
                continue
            }

            let fullPath = (target.path as NSString).appendingPathComponent(child)
            let res = forceRemoveEntry(atPath: fullPath, fm: fm)
            deleted += res.deleted
            skipped += res.skipped
        }

        return (deleted, skipped)
    }

    private static func forceRemoveEntry(atPath path: String, fm: FileManager) -> (deleted: Int, skipped: Int) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return (0, 0) }

        let fileType = st.st_mode & S_IFMT

        // シンボリックリンクはリンク自体のみ削除（リンク先は触らない）
        if fileType == S_IFLNK {
            if unlink(path) == 0 { return (1, 0) }
            return (0, 1)
        }

        // 通常ファイル・ソケット等
        if fileType != S_IFDIR {
            if unlink(path) == 0 {
                return (1, 0)
            }
            chflags(path, 0)
            chmod(path, mode_t(0o600))
            if unlink(path) == 0 {
                return (1, 0)
            }
            return (0, 1)
        }

        // ディレクトリ: まず高速一括削除を試み、失敗したら中身をボトムアップで個別救済削除
        chflags(path, 0)
        chmod(path, mode_t(0o700))

        if (try? fm.removeItem(atPath: path)) != nil {
            return (1, 0)
        }

        var subDeleted = 0
        var subSkipped = 0

        if let subItems = try? fm.contentsOfDirectory(atPath: path) {
            for sub in subItems {
                let subPath = (path as NSString).appendingPathComponent(sub)
                let subRes = forceRemoveEntry(atPath: subPath, fm: fm)
                subDeleted += subRes.deleted
                subSkipped += subRes.skipped
            }
        }

        if rmdir(path) == 0 {
            return (subDeleted + 1, subSkipped)
        }

        return (subDeleted, max(1, subSkipped))
    }
}
