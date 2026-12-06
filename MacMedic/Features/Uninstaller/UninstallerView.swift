import SwiftUI
import AppKit

enum AppRemovalMethod: String, CaseIterable, Identifiable {
    case moveToTrash = "ゴミ箱に移動（推奨）"
    case permanent   = "完全に削除"

    var id: String { rawValue }
}

struct InstalledApp: Identifiable, Hashable, Sendable {
    var id: String { path }
    let name: String
    let bundleID: String
    let version: String
    let path: String
    var sizeBytes: Int64

    var leftoverPaths: [String] {
        Self.leftovers(name: name, bundleID: bundleID)
    }

    static func leftovers(name: String, bundleID: String) -> [String] {
        let home = NSHomeDirectory()
        let safeName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates: [String] = []

        if !safeName.isEmpty && !safeName.contains("/") {
            candidates += [
                "\(home)/Library/Application Support/\(safeName)",
                "\(home)/Library/Logs/\(safeName)",
                "/Library/Application Support/\(safeName)",
            ]
        }

        if !safeID.isEmpty && !safeID.contains("/") {
            candidates += [
                "\(home)/Library/Application Support/\(safeID)",
                "\(home)/Library/Preferences/\(safeID).plist",
                "\(home)/Library/Caches/\(safeID)",
                "\(home)/Library/HTTPStorages/\(safeID)",
                "\(home)/Library/HTTPStorages/\(safeID).binarycookies",
                "\(home)/Library/WebKit/\(safeID)",
                "\(home)/Library/Saved Application State/\(safeID).savedState",
                "\(home)/Library/Containers/\(safeID)",
                "\(home)/Library/Logs/\(safeID)",
                "/Library/Preferences/\(safeID).plist",
            ]
        }

        var seen: Set<String> = []
        return candidates.filter { path in
            seen.insert(path).inserted && FileManager.default.fileExists(atPath: path)
        }
    }
}

struct AppIconView: View {
    let path: String
    let size: CGFloat

    private var iconImage: NSImage {
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: size, height: size)
        return icon
    }

    var body: some View {
        Image(nsImage: iconImage)
            .resizable()
            .frame(width: size, height: size)
    }
}

struct UninstallerView: View {
    @EnvironmentObject var authManager: AuthorizationManager
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager

    @State private var apps: [InstalledApp] = []
    @State private var searchText = ""
    @State private var isScanning = false
    @State private var selectedApp: InstalledApp?
    @State private var removalMethod: AppRemovalMethod = .moveToTrash
    @State private var showConfirm = false
    @State private var isUninstalling = false
    @State private var log: [String] = []

    private var filteredApps: [InstalledApp] {
        guard !searchText.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(searchText)
                || $0.bundleID.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        HSplitView {
            leftPane
                .frame(minWidth: 300, idealWidth: 340)

            rightPane
                .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
        }
        .task {
            if apps.isEmpty {
                await scanApps()
            }
        }
        .confirmationDialog(
            "「\(selectedApp?.name ?? "")」をアンインストールしますか？",
            isPresented: $showConfirm,
            titleVisibility: .visible
        ) {
            Button(removalMethod.rawValue, role: .destructive) {
                Task { await performUninstall() }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("アプリ本体と検出された関連設定・キャッシュファイルを一括で整理します。")
        }
    }

    // MARK: - Left Pane

    private var leftPane: some View {
        VStack(spacing: 10) {
            SectionHeader(
                title: "完全アンインストーラー",
                subtitle: "関連ファイルごと綺麗に削除",
                icon: "trash.circle.fill",
                color: .red
            )
            .padding([.horizontal, .top], 12)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("アプリ名・Bundle IDで検索…", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 12)

            if isScanning && apps.isEmpty {
                Spacer()
                ProgressView("インストール済みアプリを解析中…")
                Spacer()
            } else {
                List(selection: $selectedApp) {
                    ForEach(filteredApps) { app in
                        HStack(spacing: 10) {
                            AppIconView(path: app.path, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .lineLimit(1)
                                Text(app.bundleID)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(app.sizeBytes > 0 ? app.sizeBytes.humanReadable : "…")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                        .onTapGesture { selectedApp = app }
                        .tag(app)
                    }
                }
                .listStyle(.inset)
            }

            HStack {
                Button {
                    Task { await scanApps() }
                } label: {
                    Label(isScanning ? "更新中…" : "再スキャン", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(isScanning || isUninstalling)

                Spacer()

                Text("\(filteredApps.count) 個のアプリ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding([.horizontal, .bottom], 12)
        }
    }

    // MARK: - Right Pane

    @ViewBuilder
    private var rightPane: some View {
        if let app = selectedApp {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        AppIconView(path: app.path, size: 60)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(app.name).font(.title2.bold())
                            Text("ver \(app.version)  ·  \(app.bundleID)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("アプリ本体サイズ: \(app.sizeBytes.humanReadable)")
                                .font(.caption.bold())
                                .foregroundStyle(themeManager.currentTheme.accentColor)
                        }
                        Spacer()
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
                        } label: {
                            Label("Finderで表示", systemImage: "folder")
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding()
                    .liquidGlassCard(cornerRadius: 14)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("インストール場所").font(.subheadline.bold())
                        Text(app.path)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        Divider()

                        let leftovers = app.leftoverPaths
                        Text("同時に整理される関連ファイル（\(leftovers.count) 件）")
                            .font(.subheadline.bold())

                        if leftovers.isEmpty {
                            Label("関連する設定・キャッシュファイルは見つかりませんでした", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                        } else {
                            ForEach(leftovers, id: \.self) { path in
                                HStack(spacing: 6) {
                                    Image(systemName: "doc.badge.gearshape")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                    Text(path)
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                    .padding()
                    .liquidGlassCard(cornerRadius: 14)

                    HStack(spacing: 12) {
                        Picker("削除方法", selection: $removalMethod) {
                            ForEach(AppRemovalMethod.allCases) { method in
                                Text(method.rawValue).tag(method)
                            }
                        }
                        .pickerStyle(.segmented)

                        Button {
                            showConfirm = true
                        } label: {
                            Label(isUninstalling ? "処理中…" : "アンインストール実行", systemImage: "trash.fill")
                                .bold()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(isUninstalling)
                    }
                    .padding()
                    .liquidGlassCard(cornerRadius: 14)

                    if !log.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("実行ログ").font(.subheadline.bold())
                            Divider()
                            ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                                Text(line).font(.system(.caption, design: .monospaced))
                            }
                        }
                        .padding()
                        .liquidGlassCard(cornerRadius: 14)
                    }
                }
                .padding()
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "trash.circle")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text("アンインストールするアプリを選択")
                    .font(.headline)
                Text("左の一覧から不要になったアプリを選ぶと、関連ファイルも含めて確認できます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Actions

    private func scanApps() async {
        isScanning = true
        let found = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let roots = [
                URL(fileURLWithPath: "/Applications"),
                fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
            ]

            var urls: [URL] = []
            for root in roots {
                guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                    continue
                }
                urls += entries.filter { $0.pathExtension.lowercased() == "app" }
            }

            return urls.compactMap { url -> InstalledApp? in
                let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
                let bid = (info?["CFBundleIdentifier"] as? String) ?? ""
                if bid == Bundle.main.bundleIdentifier { return nil }

                let name = (info?["CFBundleDisplayName"] as? String)
                    ?? (info?["CFBundleName"] as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                let ver = (info?["CFBundleShortVersionString"] as? String) ?? "—"
                let bytes = CacheCleanerEngine.fastEntrySize(atPath: url.path)

                return InstalledApp(name: name, bundleID: bid, version: ver, path: url.path, sizeBytes: bytes)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }.value

        apps = found
        isScanning = false
    }

    private func performUninstall() async {
        guard let app = selectedApp else { return }
        isUninstalling = true
        log = ["🔄 \(app.name) のアンインストールを開始します…"]

        // 起動中なら安全終了
        let running = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == app.path }
        if !running.isEmpty {
            log.append("⏹ 起動中のアプリを終了しています…")
            running.forEach { $0.terminate() }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            running.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
        }

        let targets = [app.path] + app.leftoverPaths
        var adminQueue: [String] = []

        for path in targets {
            if removeDirect(path: path, method: removalMethod) {
                log.append("  ✅ \(path)")
            } else if FileManager.default.fileExists(atPath: path) {
                adminQueue.append(path)
            }
        }

        if !adminQueue.isEmpty {
            log.append("🔑 管理者権限が必要な項目を処理しています（\(adminQueue.count) 件）…")
            let cmd = buildAdminCommand(paths: adminQueue, method: removalMethod)
            do {
                _ = try await authManager.runPrivilegedShell(cmd)
                for p in adminQueue {
                    log.append(FileManager.default.fileExists(atPath: p) ? "  ⚠️ スキップ: \(p)" : "  ✅ \(p)")
                }
            } catch AuthError.userCancelled {
                log.append("🚫 管理者認証がキャンセルされました")
                isUninstalling = false
                return
            } catch {
                log.append("❌ エラー: \(error.localizedDescription)")
            }
        }

        isUninstalling = false
        if !FileManager.default.fileExists(atPath: app.path) {
            log.append("🎉 アンインストール完了！")
            appState.notify("\(app.name) をアンインストールしました ✨")
            apps.removeAll { $0.id == app.id }
            selectedApp = nil
        }
    }

    private func removeDirect(path: String, method: AppRemovalMethod) -> Bool {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: path)

        switch method {
        case .moveToTrash:
            return (try? fm.trashItem(at: url, resultingItemURL: nil)) != nil
        case .permanent:
            return (try? fm.removeItem(at: url)) != nil
        }
    }

    private func buildAdminCommand(paths: [String], method: AppRemovalMethod) -> String {
        switch method {
        case .permanent:
            return paths.map { "/bin/rm -rf \(Shell.quote($0))" }.joined(separator: "; ") + "; true"
        case .moveToTrash:
            let trash = NSHomeDirectory() + "/.Trash"
            let uid = getuid()
            let stamp = Int(Date().timeIntervalSince1970)
            return paths.enumerated().map { i, p in
                let dest = "\(trash)/\(stamp)_\(i)_\((p as NSString).lastPathComponent)"
                return "/bin/mv \(Shell.quote(p)) \(Shell.quote(dest)) && /usr/sbin/chown -R \(uid) \(Shell.quote(dest))"
            }.joined(separator: "; ") + "; true"
        }
    }
}
