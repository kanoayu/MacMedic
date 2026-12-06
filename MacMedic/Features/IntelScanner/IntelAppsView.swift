import SwiftUI
import AppKit

enum AppArchitecture: Sendable {
    case intelOnly
    case powerPC
    case universal
    case appleSilicon
    case unknown
}

enum LeftoverScope: String, CaseIterable, Identifiable {
    case withLeftovers = "関連ファイルも一緒に整理"
    case appOnly       = "アプリ本体のみ"

    var id: String { rawValue }
}

struct IntelOnlyApp: Identifiable, Sendable {
    var id: String { path }
    let name: String
    let bundleID: String
    let path: String
    let version: String
    let architecture: AppArchitecture
    let archLabel: String
    var sizeBytes: Int64
    var isSelected: Bool = false

    var leftoverPaths: [String] {
        InstalledApp.leftovers(name: name, bundleID: bundleID)
    }
}

struct RosettaStatus {
    let isAppleSilicon: Bool
    let isRosettaInstalled: Bool

    static func current() -> RosettaStatus {
        var val: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let ok = sysctlbyname("hw.optional.arm64", &val, &size, nil, 0) == 0
        let arm = ok && val == 1
        let rosetta = FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime")
        return RosettaStatus(isAppleSilicon: arm, isRosettaInstalled: rosetta)
    }
}

nonisolated enum ArchScanner {
    private static let cpuX86    = 7
    private static let cpuX86_64 = 0x0100_0007
    private static let cpuARM64  = 0x0100_000C
    private static let cpuPPC    = 18
    private static let cpuPPC64  = 0x0100_0012

    struct Result: Sendable {
        let intelApps: [IntelOnlyApp]
        let totalScanned: Int
    }

    static func scan() async -> Result {
        await Task.detached(priority: .userInitiated) {
            let bundles = collectAppBundles()
            var matched: [IntelOnlyApp] = []

            for url in bundles {
                guard let app = inspectBundle(url) else { continue }
                matched.append(app)
            }

            let sorted = matched.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return Result(intelApps: sorted, totalScanned: bundles.count)
        }.value
    }

    private static func collectAppBundles() -> [URL] {
        let fm = FileManager.default
        let roots = [
            URL(fileURLWithPath: "/Applications"),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
        ]
        var found: [URL] = []

        for root in roots {
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsPackageDescendants, .skipsHiddenFiles]
            ) else { continue }

            for case let url as URL in enumerator {
                if url.pathExtension.lowercased() == "app" {
                    found.append(url)
                    enumerator.skipDescendants()
                    continue
                }
                if enumerator.level >= 3 {
                    enumerator.skipDescendants()
                }
            }
        }
        return found
    }

    private static func inspectBundle(_ url: URL) -> IntelOnlyApp? {
        guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let execName = info["CFBundleExecutable"] as? String,
              !execName.isEmpty else {
            return nil
        }

        let execURL = url.appendingPathComponent("Contents/MacOS").appendingPathComponent(execName)
        guard let cpus = parseMachOCPUs(at: execURL), !cpus.isEmpty else { return nil }

        let arch = classify(cpus)
        guard arch == .intelOnly || arch == .powerPC else { return nil }

        let name = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let bundleID = (info["CFBundleIdentifier"] as? String) ?? ""
        let version = (info["CFBundleShortVersionString"] as? String)
            ?? (info["CFBundleVersion"] as? String)
            ?? "—"
        let size = CacheCleanerEngine.fastEntrySize(atPath: url.path)

        return IntelOnlyApp(
            name: name,
            bundleID: bundleID,
            path: url.path,
            version: version,
            architecture: arch,
            archLabel: archLabel(for: cpus),
            sizeBytes: size
        )
    }

    private static func parseMachOCPUs(at url: URL) -> [Int]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let data = handle.readData(ofLength: 512)
        guard data.count >= 8 else { return nil }

        let magic = readUInt32BE(data, offset: 0)

        // Universal FAT Binary (Big-Endian header)
        if magic == 0xCAFE_BABE || magic == 0xCAFE_BABF {
            let count = Int(readUInt32BE(data, offset: 4))
            guard count > 0, count <= 16 else { return nil }
            let stride = (magic == 0xCAFE_BABF) ? 32 : 20
            var cpus: [Int] = []
            for i in 0..<count {
                let off = 8 + i * stride
                guard off + 4 <= data.count else { break }
                cpus.append(Int(Int32(bitPattern: readUInt32BE(data, offset: off))))
            }
            return cpus
        }

        // Single-arch Little-Endian Mach-O (x86 / x86_64 / arm64)
        let magicLE = readUInt32LE(data, offset: 0)
        if magicLE == 0xFEED_FACE || magicLE == 0xFEED_FACF {
            let cpu = Int(Int32(bitPattern: readUInt32LE(data, offset: 4)))
            return [cpu]
        }

        // Single-arch Big-Endian Mach-O (PowerPC)
        if magic == 0xFEED_FACE || magic == 0xFEED_FACF {
            let cpu = Int(Int32(bitPattern: readUInt32BE(data, offset: 4)))
            return [cpu]
        }

        return nil
    }

    private static func classify(_ cpus: [Int]) -> AppArchitecture {
        let hasARM = cpus.contains(cpuARM64)
        let hasIntel = cpus.contains(cpuX86_64) || cpus.contains(cpuX86)
        let hasPPC = cpus.contains(cpuPPC) || cpus.contains(cpuPPC64)

        if hasARM && hasIntel { return .universal }
        if hasARM { return .appleSilicon }
        if hasIntel { return .intelOnly }
        if hasPPC { return .powerPC }
        return .unknown
    }

    private static func archLabel(for cpus: [Int]) -> String {
        var tags: [String] = []
        if cpus.contains(cpuX86_64) { tags.append("x86_64") }
        if cpus.contains(cpuX86) { tags.append("i386") }
        if cpus.contains(cpuPPC) || cpus.contains(cpuPPC64) { tags.append("PowerPC") }
        return tags.isEmpty ? "Intel" : tags.joined(separator: " + ")
    }

    private static func readUInt32BE(_ data: Data, offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset]) << 24
        let b1 = UInt32(data[offset + 1]) << 16
        let b2 = UInt32(data[offset + 2]) << 8
        let b3 = UInt32(data[offset + 3])
        return b0 | b1 | b2 | b3
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1]) << 8
        let b2 = UInt32(data[offset + 2]) << 16
        let b3 = UInt32(data[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }
}

struct IntelAppsView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var authManager: AuthorizationManager
    @EnvironmentObject var themeManager: ThemeManager

    @State private var apps: [IntelOnlyApp] = []
    @State private var totalScanned = 0
    @State private var isScanning = false
    @State private var isRemoving = false
    @State private var method: AppRemovalMethod = .moveToTrash
    @State private var scope: LeftoverScope = .withLeftovers
    @State private var showConfirm = false
    @State private var log: [String] = []

    private let rosetta = RosettaStatus.current()

    private var selectedApps: [IntelOnlyApp] {
        apps.filter(\.isSelected)
    }

    private var selectedBytes: Int64 {
        selectedApps.reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    SectionHeader(
                        title: "Intel専用アプリ検出・整理",
                        subtitle: "macOS 28以降のRosetta縮小に備え、Apple Silicon非対応（x86_64のみ）のアプリを高速検出",
                        icon: "cpu.fill",
                        color: .indigo
                    )
                    Spacer()
                    Button {
                        Task { await runScan() }
                    } label: {
                        Label(isScanning ? "解析中…" : "再スキャン", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(themeManager.currentTheme.accentColor)
                    .disabled(isScanning || isRemoving)
                }

                rosettaBanner
                actionToolbar
                appListSection
                logSection
            }
            .padding()
        }
        .task {
            if apps.isEmpty {
                await runScan()
            }
        }
        .confirmationDialog(
            "選択した \(selectedApps.count) 個の Intel専用アプリを整理しますか？",
            isPresented: $showConfirm,
            titleVisibility: .visible
        ) {
            Button(method.rawValue, role: .destructive) {
                Task { await removeSelected() }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("\(scope.rawValue)（合計 \(selectedBytes.humanReadable)）")
        }
    }

    private var rosettaBanner: some View {
        HStack(spacing: 14) {
            Image(systemName: "cpu")
                .font(.system(size: 26))
                .foregroundStyle(.indigo)
            VStack(alignment: .leading, spacing: 2) {
                Text(rosetta.isAppleSilicon
                     ? "Apple Silicon Mac  ·  Rosetta 2: \(rosetta.isRosettaInstalled ? "導入済み" : "未導入")"
                     : "Intel Mac で実行中")
                    .font(.subheadline.bold())
                Text("Mach-O バイナリヘッダーを直接解析し、全 \(totalScanned) 個のアプリから Intel/PowerPC 専用アプリ \(apps.count) 個を検出しました。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 14)
    }

    private var actionToolbar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Picker("削除方式", selection: $method) {
                    ForEach(AppRemovalMethod.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 300)

                Picker("範囲", selection: $scope) {
                    ForEach(LeftoverScope.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 300)

                Spacer()
            }

            HStack {
                Button("すべて選択") {
                    for i in apps.indices { apps[i].isSelected = true }
                }
                .controlSize(.small)
                .disabled(apps.isEmpty || isRemoving)

                Button("選択解除") {
                    for i in apps.indices { apps[i].isSelected = false }
                }
                .controlSize(.small)
                .disabled(selectedApps.isEmpty || isRemoving)

                Spacer()

                Button {
                    showConfirm = true
                } label: {
                    Label(
                        isRemoving ? "整理中…" : "選択した \(selectedApps.count) 個を整理（\(selectedBytes.humanReadable)）",
                        systemImage: "trash.fill"
                    )
                    .bold()
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .disabled(selectedApps.isEmpty || isRemoving || isScanning)
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 14)
    }

    @ViewBuilder
    private var appListSection: some View {
        if isScanning {
            HStack {
                Spacer()
                ProgressView("Mach-O アーキテクチャを高速検査中…")
                Spacer()
            }
            .padding(36)
            .liquidGlassCard(cornerRadius: 14)
        } else if apps.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(.green)
                Text("Intel専用アプリは見つかりませんでした ✨")
                    .font(.headline)
                Text("インストールされているアプリはすべて Apple Silicon (arm64) ネイティブ対応済みです！")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(36)
            .liquidGlassCard(cornerRadius: 14)
        } else {
            LazyVStack(spacing: 10) {
                ForEach($apps) { $app in
                    IntelAppRowCard(app: $app)
                }
            }
        }
    }

    @ViewBuilder
    private var logSection: some View {
        if !log.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("整理ログ").font(.subheadline.bold())
                Divider()
                ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(.caption, design: .monospaced))
                }
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)
        }
    }

    private func runScan() async {
        isScanning = true
        let res = await ArchScanner.scan()
        apps = res.intelApps
        totalScanned = res.totalScanned
        isScanning = false
    }

    private func removeSelected() async {
        let targets = selectedApps
        guard !targets.isEmpty else { return }

        isRemoving = true
        log = ["🧹 Intel専用アプリの整理を開始します（\(targets.count) 件）…"]

        var adminPaths: [String] = []
        var removedAppIDs: Set<String> = []

        for app in targets {
            let running = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == app.path }
            running.forEach { $0.terminate() }

            let paths = scope == .withLeftovers ? ([app.path] + app.leftoverPaths) : [app.path]
            for path in paths {
                if removeItem(path) {
                    log.append("  ✅ \(path)")
                } else if FileManager.default.fileExists(atPath: path) {
                    adminPaths.append(path)
                }
            }

            if !FileManager.default.fileExists(atPath: app.path) {
                removedAppIDs.insert(app.id)
            }
        }

        if !adminPaths.isEmpty {
            log.append("🔑 管理者権限で残りの項目を処理中（\(adminPaths.count) 件）…")
            let cmd = buildAdminCommand(adminPaths)
            do {
                _ = try await authManager.runPrivilegedShell(cmd)
                for app in targets where !FileManager.default.fileExists(atPath: app.path) {
                    removedAppIDs.insert(app.id)
                }
            } catch AuthError.userCancelled {
                log.append("🚫 キャンセルされました")
            } catch {
                log.append("❌ エラー: \(error.localizedDescription)")
            }
        }

        apps.removeAll { removedAppIDs.contains($0.id) }
        log.append("🎉 整理完了！（\(removedAppIDs.count) アプリ完了）")
        isRemoving = false
        appState.notify("Intel専用アプリ \(removedAppIDs.count) 個を整理しました ✨")
    }

    private func removeItem(_ path: String) -> Bool {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: path)
        switch method {
        case .moveToTrash: return (try? fm.trashItem(at: url, resultingItemURL: nil)) != nil
        case .permanent:   return (try? fm.removeItem(at: url)) != nil
        }
    }

    private func buildAdminCommand(_ paths: [String]) -> String {
        switch method {
        case .permanent:
            return paths.map { "/bin/rm -rf \(Shell.quote($0))" }.joined(separator: "; ") + "; true"
        case .moveToTrash:
            let trash = NSHomeDirectory() + "/.Trash"
            let uid = getuid()
            let stamp = Int(Date().timeIntervalSince1970)
            return paths.enumerated().map { idx, path in
                let dest = "\(trash)/\(stamp)_\(idx)_\((path as NSString).lastPathComponent)"
                return "/bin/mv \(Shell.quote(path)) \(Shell.quote(dest)) && /usr/sbin/chown -R \(uid) \(Shell.quote(dest))"
            }.joined(separator: "; ") + "; true"
        }
    }
}

private struct IntelAppRowCard: View {
    @Binding var app: IntelOnlyApp

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(path: app.path, size: 38)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.system(size: 13, weight: .bold))
                        .lineLimit(1)

                    Text(app.architecture == .powerPC ? "PowerPC (起動不可)" : "Intel専用 · \(app.archLabel)")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill((app.architecture == .powerPC ? Color.red : Color.indigo).opacity(0.18)))
                        .foregroundStyle(app.architecture == .powerPC ? .red : .indigo)
                }

                Text("ver \(app.version)  ·  \(app.bundleID.isEmpty ? "Bundle IDなし" : app.bundleID)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(app.path)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Text(app.sizeBytes.humanReadable)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Finderで表示")

            Toggle("", isOn: $app.isSelected)
                .labelsHidden()
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(app.isSelected ? Color.indigo.opacity(0.55) : Color.clear, lineWidth: 1.5)
        )
    }
}
