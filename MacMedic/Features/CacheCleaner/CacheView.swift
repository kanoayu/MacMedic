import SwiftUI

struct CacheView: View {
    @EnvironmentObject var authManager: AuthorizationManager
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager
    @StateObject private var helper = CleanerHelper.shared

    @State private var categories: [CacheCategoryItem] = CacheCleanerEngine.defaultCategories()
    @State private var isScanning = false
    @State private var isCleaning = false
    @State private var isSettingUp = false
    @State private var showSetupPrompt = false
    @State private var lastFreedBytes: Int64? = nil
    @State private var log: [String] = []

    private var selectedBytes: Int64 {
        categories.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    private var totalMeasuredBytes: Int64 {
        categories.reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerBar
                touchIDCard
                summaryActionCard
                categoriesGrid
                logCard
            }
            .padding()
        }
        .task {
            await helper.refreshStatus()
            await runParallelScan()
        }
        .alert("Touch ID だけで削除できるようにしますか？", isPresented: $showSetupPrompt) {
            Button(helper.status == .outdated ? "ヘルパーを更新して実行" : "セットアップして実行") {
                Task { await setupAndClean() }
            }
            Button("今回はパスワードで実行") {
                Task { await executeClean(using: .password) }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("最初の1回だけ管理者パスワードを入力すると、次回からはシステム領域の一時ファイルも Touch ID だけで瞬時にクリーンアップできます。")
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack {
            SectionHeader(
                title: "キャッシュ・一時ファイル完全削除",
                subtitle: "Darwin一時領域・アプリ＆ブラウザキャッシュ・不要ログを高速解析して徹底クリーンアップ",
                icon: "bolt.horizontal.circle.fill",
                color: .orange
            )

            Spacer()

            Menu {
                Button("推奨項目を選択（ゴミ箱以外）") {
                    for i in categories.indices {
                        categories[i].isSelected = (categories[i].id != "trash_bins")
                    }
                }
                Button("すべて選択") {
                    for i in categories.indices { categories[i].isSelected = true }
                }
                Button("すべて解除") {
                    for i in categories.indices { categories[i].isSelected = false }
                }
            } label: {
                Label("選択プリセット", systemImage: "checklist")
            }
            .disabled(isCleaning)

            Button {
                Task { await runParallelScan() }
            } label: {
                Label(isScanning ? "高速計測中…" : "再スキャン", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(isScanning || isCleaning)
        }
    }

    // MARK: - Touch ID Card

    private var touchIDCard: some View {
        HStack(spacing: 12) {
            Image(systemName: helper.status == .installed ? "touchid" : "lock.shield.fill")
                .font(.system(size: 24))
                .foregroundStyle(helper.status == .installed ? .green : .orange)
                .frame(width: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(touchIDTitle).font(.subheadline.bold())
                Text(touchIDSubtitle).font(.caption).foregroundStyle(.secondary)
            }

            Spacer()

            if isSettingUp {
                ProgressView().controlSize(.small)
            }

            switch helper.status {
            case .installed:
                Button("解除") { Task { await removeHelper() } }
                    .buttonStyle(.bordered)
                    .disabled(isSettingUp || isCleaning)
            case .outdated, .missing:
                Button(helper.status == .outdated ? "更新する" : "セットアップ") {
                    Task { await setupHelper() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(isSettingUp || isCleaning)
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 14)
    }

    private var touchIDTitle: String {
        switch helper.status {
        case .installed: return "Touch ID 認証モード：有効 ✨"
        case .outdated:  return "Touch ID 認証モード：v3.0 ヘルパーへの更新が必要です"
        case .missing:   return "Touch ID 認証モード：未セットアップ"
        }
    }

    private var touchIDSubtitle: String {
        let method = authManager.canUseTouchID ? "Touch ID" : "ログイン認証"
        switch helper.status {
        case .installed: return "システム領域の一時ファイルもパスワード入力なし（\(method) のみ）で削除できます"
        case .outdated:  return "新バージョンの徹底削除エンジンに対応させるため、1回だけ更新してください"
        case .missing:   return "初回だけ管理者パスワードで有効化すると、以降は \(method) だけで削除できます"
        }
    }

    // MARK: - Summary Action Card

    private var summaryActionCard: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text("選択中のクリーンアップ対象")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(selectedBytes.humanReadable)
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundStyle(themeManager.currentTheme.accentColor)

                    Text("/ 検出合計 \(totalMeasuredBytes.humanReadable)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if isScanning {
                        ProgressView().controlSize(.small)
                    }
                }

                if let freed = lastFreedBytes {
                    Text("✨ 直前のクリーンアップで \(freed.humanReadable) の空き容量を回復しました！")
                        .font(.caption2.bold())
                        .foregroundStyle(.green)
                }
            }

            Spacer()

            Button {
                triggerClean()
            } label: {
                Label(
                    isCleaning ? "徹底クリーン中…" : "一括クリーンアップ実行",
                    systemImage: "sparkles"
                )
                .font(.system(size: 14, weight: .bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(themeManager.currentTheme.accentColor)
            .controlSize(.large)
            .disabled(isCleaning || isSettingUp || categories.filter(\.isSelected).isEmpty)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 16)
    }

    // MARK: - Categories Grid

    private var categoriesGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            ForEach($categories) { $cat in
                CacheCategoryTile(category: $cat)
            }
        }
    }

    // MARK: - Log

    @ViewBuilder
    private var logCard: some View {
        if !log.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("実行ログ", systemImage: "terminal.fill")
                        .font(.subheadline.bold())
                    Spacer()
                    Button("クリア") { log = [] }
                        .controlSize(.small)
                        .buttonStyle(.borderless)
                }
                Divider()
                ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)
        }
    }

    // MARK: - Logic

    private func runParallelScan() async {
        guard !isScanning else { return }
        isScanning = true

        for i in categories.indices {
            categories[i].isScanning = true
        }

        let snapshot = categories

        await withTaskGroup(of: (String, Int64).self) { group in
            for item in snapshot {
                group.addTask {
                    let bytes = await CacheCleanerEngine.measureCategory(item)
                    return (item.id, bytes)
                }
            }

            for await (id, bytes) in group {
                if let idx = categories.firstIndex(where: { $0.id == id }) {
                    categories[idx].sizeBytes = bytes
                    categories[idx].isScanning = false
                }
            }
        }

        isScanning = false
    }

    private func triggerClean() {
        let needsSystem = CacheCleanerEngine.hasSystemTargets(categories)
        guard needsSystem, helper.status != .installed else {
            Task { await executeClean(using: .touchID) }
            return
        }
        showSetupPrompt = true
    }

    private func setupHelper() async {
        isSettingUp = true
        defer { isSettingUp = false }

        do {
            try await helper.install()
            guard helper.status == .installed else {
                appState.notify("ヘルパーの有効化を確認できませんでした", kind: .error)
                return
            }
            appState.notify("Touch ID 認証モードを有効にしました ✨")
        } catch AuthError.userCancelled {
            appState.notify("セットアップをキャンセルしました", kind: .warning)
        } catch {
            appState.notify("セットアップ失敗: \(error.localizedDescription)", kind: .error)
        }
    }

    private func removeHelper() async {
        isSettingUp = true
        defer { isSettingUp = false }

        do {
            try await helper.uninstall()
            appState.notify("Touch ID 認証モードを解除しました")
        } catch AuthError.userCancelled {
            return
        } catch {
            appState.notify("解除失敗: \(error.localizedDescription)", kind: .error)
        }
    }

    private func setupAndClean() async {
        await setupHelper()
        let mode: PrivilegeMode = helper.status == .installed ? .touchID : .password
        await executeClean(using: mode)
    }

    private func executeClean(using privilege: PrivilegeMode) async {
        isCleaning = true
        log = ["🚀 MacMedic v3.0 高速ディープクリーンアップを開始します…"]

        let report = await CacheCleanerEngine.cleanSelected(
            categories: categories,
            privilege: privilege,
            authManager: authManager
        ) { line in
            log.append(line)
        }

        guard report.outcome == .completed else {
            log.append("🚫 認証がキャンセルされたため中止しました")
            isCleaning = false
            return
        }

        lastFreedBytes = report.totalFreedBytes
        log.append("🎉 完了！ 合計 \(report.totalFreedBytes.humanReadable) を解放しました（削除 \(report.totalDeletedItems) 件）")

        isCleaning = false
        appState.notify("クリーンアップ完了！ \(report.totalFreedBytes.humanReadable) 解放しました ✨")
        await runParallelScan()
    }
}

private struct CacheCategoryTile: View {
    @Binding var category: CacheCategoryItem

    private var tileColor: Color {
        switch category.accentHex {
        case "amber":  return .orange
        case "blue":   return .blue
        case "cyan":   return .cyan
        case "teal":   return .teal
        case "orange": return .orange
        case "indigo": return .indigo
        case "brown":  return .brown
        case "red":    return .red
        default:       return .accentColor
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(tileColor.opacity(0.15))
                    .frame(width: 42, height: 42)
                Image(systemName: category.icon)
                    .font(.system(size: 20))
                    .foregroundStyle(tileColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(category.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(category.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if category.isScanning {
                        ProgressView().controlSize(.mini)
                        Text("計測中…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(category.sizeBytes.humanReadable)
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(category.sizeBytes > 0 ? tileColor : .secondary)
                    }
                }
            }

            Spacer()

            Toggle("", isOn: $category.isSelected)
                .labelsHidden()
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 12)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(category.isSelected ? tileColor.opacity(0.5) : Color.clear, lineWidth: 1.5)
        )
    }
}
