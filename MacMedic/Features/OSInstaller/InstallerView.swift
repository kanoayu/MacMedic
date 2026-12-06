import SwiftUI
import AppKit

struct ExternalDiskItem: Identifiable, Hashable {
    var id: String { bsdName }
    let bsdName: String
    let volumeName: String
    let mountPoint: String
    let sizeBytes: Int64
}

struct InstallerView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var authManager: AuthorizationManager
    @EnvironmentObject var themeManager: ThemeManager
    @StateObject private var catalog = CatalogManager.shared

    @State private var selectedEntry: MacOSInstallerEntry?
    @State private var localInstallers: [String] = []
    @State private var selectedLocalInstaller: String = ""
    @State private var externalDisks: [ExternalDiskItem] = []
    @State private var selectedDisk: ExternalDiskItem?

    @State private var isDownloading = false
    @State private var downloadStatus = ""
    @State private var isCreatingUSB = false
    @State private var showUSBConfirm = false
    @State private var log: [String] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    SectionHeader(
                        title: "macOS インストーラー取得 ＆ 起動USB作成",
                        subtitle: "Apple公式カタログから最新マイナービルドを自動検出してダウンロード・USBメディアを作成",
                        icon: "arrow.down.circle.fill",
                        color: .blue
                    )
                    Spacer()
                    Button {
                        if let url = URL(string: "https://support.apple.com/ja-jp/102662") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Label("Apple公式ガイド", systemImage: "safari")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        Task { await catalog.refreshFromAppleServer() }
                    } label: {
                        Label(catalog.isRefreshing ? "カタログ取得中…" : "Appleサーバー再チェック", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(themeManager.currentTheme.accentColor)
                    .disabled(catalog.isRefreshing || isDownloading)
                }

                catalogDownloadCard
                usbCreatorCard
                logCard
            }
            .padding()
        }
        .task {
            await scanLocalInstallersAndDisks()
            if catalog.entries.isEmpty {
                await catalog.refreshFromAppleServer()
            }
            if selectedEntry == nil {
                selectedEntry = catalog.entries.first
            }
        }
        .confirmationDialog(
            "「\(selectedDisk?.volumeName ?? "")」を消去して起動可能USBインストーラーを作成しますか？",
            isPresented: $showUSBConfirm,
            titleVisibility: .visible
        ) {
            Button("消去して作成する", role: .destructive) {
                Task { await createBootableUSB() }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("選択した外部ドライブ内のデータはすべて消去されます。バックアップを確認してから実行してください。")
        }
    }

    // MARK: - Download Card

    private var catalogDownloadCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("1. Apple 公式 CDN から macOS フルインストーラーを取得", systemImage: "icloud.and.arrow.down.fill")
                    .font(.headline)
                Spacer()
                if catalog.isRefreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Text("\(catalog.entries.count) ビルド検出済み")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if catalog.entries.isEmpty {
                Text(catalog.isRefreshing ? "Apple Software Update カタログを解析中…" : "カタログを取得するには右上の「Appleサーバー再チェック」を押してください。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                Picker("ダウンロードするビルド", selection: $selectedEntry) {
                    ForEach(catalog.entries) { entry in
                        Text("\(entry.title) \(entry.version)（Build \(entry.build) · \(entry.sizeBytes.humanReadable)）")
                            .tag(Optional(entry))
                    }
                }

                if let entry = selectedEntry ?? catalog.entries.first {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(entry.title) \(entry.version)  ·  Build \(entry.build)")
                                .font(.subheadline.bold())
                            Text("Product ID: \(entry.productID)  ·  サイズ: \(entry.sizeBytes.humanReadable)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()

                        Button {
                            if let url = URL(string: entry.pkgURL) {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            Label("ブラウザで直接保存", systemImage: "globe")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            Task { await downloadAndUnpack(entry) }
                        } label: {
                            Label(isDownloading ? "ダウンロード＆展開中…" : "/Applications へ自動取得", systemImage: "arrow.down.doc.fill")
                                .bold()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .disabled(isDownloading)
                    }

                    if !downloadStatus.isEmpty {
                        HStack(spacing: 8) {
                            if isDownloading { ProgressView().controlSize(.small) }
                            Text(downloadStatus).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
        .onChange(of: catalog.entries) { newList in
            if selectedEntry == nil { selectedEntry = newList.first }
        }
    }

    // MARK: - USB Creator Card

    private var usbCreatorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("2. 起動可能 USB インストールメディアの作成 (createinstallmedia)", systemImage: "externaldrive.fill.badge.plus")
                    .font(.headline)
                Spacer()
                Button {
                    Task { await scanLocalInstallersAndDisks() }
                } label: {
                    Label("ドライブ再検出", systemImage: "arrow.clockwise")
                        .font(.caption)
                }
                .controlSize(.small)
            }

            if localInstallers.isEmpty {
                Text("ℹ️ `/Applications` 内に「Install macOS ... .app」が見つかりません。上の手順1で取得するとここに自動表示されます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker("使用するインストーラー", selection: $selectedLocalInstaller) {
                    ForEach(localInstallers, id: \.self) { path in
                        Text((path as NSString).lastPathComponent).tag(path)
                    }
                }
            }

            if externalDisks.isEmpty {
                Text("ℹ️ 接続されている外部USBドライブが見つかりません（16GB以上のUSBメモリ等を接続してください）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker("書き込み先USBドライブ", selection: $selectedDisk) {
                    ForEach(externalDisks) { d in
                        Text("\(d.volumeName) (\(d.bsdName) · \(d.sizeBytes.humanReadable))").tag(Optional(d))
                    }
                }
            }

            HStack {
                Spacer()
                Button {
                    showUSBConfirm = true
                } label: {
                    Label(isCreatingUSB ? "USBメディア作成中…" : "起動可能USBを作成", systemImage: "bolt.horizontal.fill")
                        .bold()
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(localInstallers.isEmpty || selectedDisk == nil || isCreatingUSB || isDownloading)
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
    }

    @ViewBuilder
    private var logCard: some View {
        if !log.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("処理ログ").font(.subheadline.bold())
                Divider()
                ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(.caption, design: .monospaced))
                }
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)
        }
    }

    // MARK: - Logic

    private func scanLocalInstallersAndDisks() async {
        let fm = FileManager.default
        if let apps = try? fm.contentsOfDirectory(atPath: "/Applications") {
            localInstallers = apps
                .filter { $0.hasPrefix("Install macOS") && $0.hasSuffix(".app") }
                .map { "/Applications/\($0)" }
                .sorted()
            if selectedLocalInstaller.isEmpty, let first = localInstallers.first {
                selectedLocalInstaller = first
            }
        }

        let res = await Shell.runAsync("diskutil list -plist external physical 2>/dev/null")
        guard let data = res.output.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let disks = plist["AllDisksAndPartitions"] as? [[String: Any]] else {
            externalDisks = []
            return
        }

        var found: [ExternalDiskItem] = []
        for d in disks {
            guard let parts = d["Partitions"] as? [[String: Any]] else { continue }
            for p in parts {
                guard let mp = p["MountPoint"] as? String, !mp.isEmpty,
                      let vol = p["VolumeName"] as? String,
                      let bsd = p["DeviceIdentifier"] as? String else { continue }
                // 現在プロジェクトが開かれているボリューム（Mac_Data 等）を誤消去しないよう除外
                if Bundle.main.bundlePath.hasPrefix(mp) { continue }
                let sz = (p["Size"] as? NSNumber)?.int64Value ?? 0
                found.append(ExternalDiskItem(bsdName: bsd, volumeName: vol, mountPoint: mp, sizeBytes: sz))
            }
        }
        externalDisks = found
        if selectedDisk == nil { selectedDisk = found.first }
    }

    private func downloadAndUnpack(_ entry: MacOSInstallerEntry) async {
        isDownloading = true
        defer { isDownloading = false }

        let destPkg = FileManager.default.temporaryDirectory.appendingPathComponent("InstallAssistant-\(entry.build).pkg")
        try? FileManager.default.removeItem(at: destPkg)

        downloadStatus = "\(entry.displayLabel) の InstallAssistant.pkg をダウンロード中…"
        log.append("⬇️ 取得開始: \(entry.pkgURL)")

        let dl = await Shell.runAsync("/usr/bin/curl -fL --retry 3 -o \(Shell.quote(destPkg.path)) \(Shell.quote(entry.pkgURL))")
        guard dl.succeeded, FileManager.default.fileExists(atPath: destPkg.path) else {
            downloadStatus = "ダウンロードに失敗しました"
            log.append("❌ ダウンロード失敗: \(dl.error)")
            appState.notify("ダウンロードに失敗しました", kind: .error)
            return
        }

        downloadStatus = "管理者権限で /Applications にインストーラーを展開中…"
        log.append("📦 パッケージ展開中: \(destPkg.path)")

        do {
            _ = try await authManager.runPrivilegedShell("/usr/sbin/installer -pkg \(Shell.quote(destPkg.path)) -target /")
            try? FileManager.default.removeItem(at: destPkg)
            downloadStatus = "展開完了！ /Applications に配置されました ✨"
            log.append("🎉 \(entry.displayLabel) の展開が完了しました！")
            appState.notify("\(entry.title) インストーラーの展開が完了しました ✨")
            await scanLocalInstallersAndDisks()
        } catch AuthError.userCancelled {
            downloadStatus = "展開がキャンセルされました"
        } catch {
            downloadStatus = "展開エラー: \(error.localizedDescription)"
            log.append("❌ 展開エラー: \(error.localizedDescription)")
        }
    }

    private func createBootableUSB() async {
        guard let disk = selectedDisk, !selectedLocalInstaller.isEmpty else { return }
        let tool = "\(selectedLocalInstaller)/Contents/Resources/createinstallmedia"
        guard FileManager.default.isExecutableFile(atPath: tool) else {
            appState.notify("createinstallmedia が見つかりません", kind: .error)
            return
        }

        isCreatingUSB = true
        defer { isCreatingUSB = false }

        log.append("🚀 起動可能USB作成を開始: \(disk.mountPoint)")
        let cmd = "\(Shell.quote(tool)) --volume \(Shell.quote(disk.mountPoint)) --nointeraction"

        do {
            let out = try await authManager.runPrivilegedShell(cmd)
            log.append(out)
            log.append("🎉 起動可能USBインストーラーの作成が完了しました！")
            appState.notify("起動可能USBの作成が完了しました ✨")
        } catch AuthError.userCancelled {
            log.append("🚫 キャンセルされました")
        } catch {
            log.append("❌ USB作成エラー: \(error.localizedDescription)")
            appState.notify("USB作成に失敗しました", kind: .error)
        }
    }
}
