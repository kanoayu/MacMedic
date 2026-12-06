import SwiftUI
import AppKit

struct LeftoversView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var authManager: AuthorizationManager
    @EnvironmentObject var themeManager: ThemeManager
    @StateObject private var helper = CleanerHelper.shared

    @State private var items: [LeftoverItem] = []
    @State private var installedAppCount = 0
    @State private var scannedLocations = 0
    @State private var isScanning = false
    @State private var isCleaning = false
    @State private var isSettingUp = false

    @State private var searchText = ""
    @State private var confidenceFilter: LeftoverFilter = .all
    @State private var categoryFilter: LeftoverCategory? = nil
    @State private var removalMode: LeftoverRemovalMode = .trash

    @State private var showConfirm = false
    @State private var showSetupPrompt = false
    @State private var showIgnoreSheet = false
    @State private var ignoredPaths: [String] = []
    @State private var log: [String] = []

    private var filteredItems: [LeftoverItem] {
        items.filter { item in
            switch confidenceFilter {
            case .all:        break
            case .highOnly:   guard item.confidence == .high else { return false }
            case .mediumOnly: guard item.confidence == .medium else { return false }
            }
            if let cat = categoryFilter, item.category != cat { return false }
            guard !searchText.isEmpty else { return true }
            return item.displayAppName.localizedCaseInsensitiveContains(searchText)
                || item.path.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var groups: [LeftoverGroup] {
        Dictionary(grouping: filteredItems, by: \.groupKey).map { key, list in
            let conf: LeftoverConfidence = list.contains { $0.confidence == .high } ? .high : .medium
            return LeftoverGroup(
                id: key,
                displayName: list.first?.displayAppName ?? key,
                confidence: conf,
                items: list.sorted { $0.sizeBytes > $1.sizeBytes }
            )
        }
        .sorted { lhs, rhs in
            if lhs.confidence != rhs.confidence { return lhs.confidence == .high }
            if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    private var selectedItems: [LeftoverItem] { items.filter(\.isSelected) }
    private var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.sizeBytes } }
    private var highItems: [LeftoverItem] { items.filter { $0.confidence == .high } }
    private var mediumItems: [LeftoverItem] { items.filter { $0.confidence == .medium } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerBar
                touchIDCard
                summaryCard
                filterBar
                contentSection
                logSection
            }
            .padding()
        }
        .task {
            await helper.refreshStatus()
            ignoredPaths = Array(LeftoverIgnoreStore.shared.all()).sorted()
            if items.isEmpty { await rescan() }
        }
        .confirmationDialog(
            removalMode == .trash
                ? "選択した \(selectedItems.count) 件をゴミ箱へ移動しますか？"
                : "選択した \(selectedItems.count) 件を完全に削除しますか？",
            isPresented: $showConfirm,
            titleVisibility: .visible
        ) {
            Button(removalMode.rawValue, role: .destructive) { startClean() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("合計 \(selectedBytes.humanReadable) を整理します。")
        }
        .alert("Touch ID だけで残存ファイルを削除できるようにしますか？", isPresented: $showSetupPrompt) {
            Button(helper.status == .outdated ? "ヘルパーを更新して実行" : "セットアップして実行") {
                Task { await setupAndClean() }
            }
            Button("今回はパスワードで実行") {
                Task { await executeClean(using: .password) }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("最初の1回だけ管理者パスワードで有効化すると、次回からはシステム領域の残存データや孤立起動項目も Touch ID だけで削除できます。")
        }
        .sheet(isPresented: $showIgnoreSheet) {
            IgnoredItemsSheet(ignoredPaths: $ignoredPaths) {
                Task { await rescan() }
            }
        }
    }

    private var headerBar: some View {
        HStack {
            SectionHeader(
                title: "残存ファイル削除",
                subtitle: "アンインストール済みアプリの残骸・孤立した起動項目を安全にスキャン＆一括整理",
                icon: "folder.badge.minus",
                color: .purple
            )
            Spacer()
            Button {
                ignoredPaths = Array(LeftoverIgnoreStore.shared.all()).sorted()
                showIgnoreSheet = true
            } label: {
                Label("保護リスト (\(ignoredPaths.count))", systemImage: "shield.lefthalf.filled")
            }
            .buttonStyle(.bordered)

            Button {
                Task { await rescan() }
            } label: {
                Label(isScanning ? "スキャン中…" : "再スキャン", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .tint(themeManager.currentTheme.accentColor)
            .disabled(isScanning || isCleaning)
        }
    }

    private var touchIDCard: some View {
        HStack(spacing: 12) {
            Image(systemName: helper.status == .installed ? "touchid" : "lock.shield.fill")
                .font(.system(size: 24))
                .foregroundStyle(helper.status == .installed ? .green : .orange)
                .frame(width: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(helper.status == .installed ? "Touch ID 認証モード：有効 ✨" : "Touch ID 認証モード：\(helper.status == .outdated ? "更新が必要です" : "未セットアップ")")
                    .font(.subheadline.bold())
                Text(helper.status == .installed
                     ? "システム領域の残存ファイルや孤立起動項目も Touch ID だけで削除できます"
                     : "有効化すると /Library 配下の残存ファイル削除もパスワード入力不要になります")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isSettingUp { ProgressView().controlSize(.small) }

            if helper.status == .installed {
                Button("解除") { Task { await removeHelper() } }
                    .buttonStyle(.bordered)
                    .disabled(isSettingUp || isCleaning)
            } else {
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

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                statBox("高確度（残骸確実）", "\(highItems.count) 件", highItems.reduce(Int64(0)) { $0 + $1.sizeBytes }.humanReadable, color: .orange)
                statBox("要確認（名前不一致）", "\(mediumItems.count) 件", mediumItems.reduce(Int64(0)) { $0 + $1.sizeBytes }.humanReadable, color: .yellow)
                statBox("選択中の整理対象", "\(selectedItems.count) 件", selectedBytes.humanReadable, color: .purple)
            }

            HStack(spacing: 10) {
                Picker("削除方法", selection: $removalMode) {
                    ForEach(LeftoverRemovalMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)

                Menu {
                    Button("高確度のみ選択") { applySelection(.highConfidenceOnly) }
                    Button("表示中をすべて選択") { applySelection(.allVisible) }
                    Button("すべて解除") { applySelection(.none) }
                } label: {
                    Label("一括選択", systemImage: "checklist")
                }

                Spacer()

                Button {
                    showConfirm = true
                } label: {
                    Label(isCleaning ? "削除中…" : "選択した \(selectedItems.count) 件を整理", systemImage: "trash.fill")
                        .bold()
                }
                .buttonStyle(.borderedProminent)
                .tint(removalMode == .trash ? themeManager.currentTheme.accentColor : .red)
                .disabled(selectedItems.isEmpty || isScanning || isCleaning || isSettingUp)
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func statBox(_ title: String, _ count: String, _ bytes: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(count).font(.system(size: 18, weight: .bold)).foregroundStyle(color)
            Text(bytes).font(.system(size: 11, weight: .semibold, design: .monospaced))
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("アプリ名やパスで検索…", text: $searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))

            Picker("確度", selection: $confidenceFilter) {
                ForEach(LeftoverFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 260)

            Menu {
                Button("全カテゴリ") { categoryFilter = nil }
                Divider()
                ForEach(LeftoverCategory.allCases) { cat in
                    Button { categoryFilter = cat } label: { Label(cat.rawValue, systemImage: cat.icon) }
                }
            } label: {
                Label(categoryFilter?.rawValue ?? "全カテゴリ", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private var contentSection: some View {
        if isScanning {
            VStack(spacing: 10) {
                ProgressView()
                Text("インストール済みアプリ（\(installedAppCount)個）とライブラリを照合中…")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(40)
            .liquidGlassCard(cornerRadius: 14)
        } else if groups.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 36)).foregroundStyle(.green)
                Text(items.isEmpty ? "残存ファイルは見つかりませんでした ✨" : "条件に一致する項目はありません").font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(36)
            .liquidGlassCard(cornerRadius: 14)
        } else {
            LazyVStack(spacing: 10) {
                ForEach(groups) { group in
                    LeftoverGroupRow(
                        group: group,
                        onToggleGroup: { toggleGroup(group) },
                        onToggleItem: { toggleItem($0) },
                        onIgnore: { ignoreItems($0) }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var logSection: some View {
        if !log.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("削除ログ").font(.subheadline.bold())
                Divider()
                ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(.caption, design: .monospaced))
                }
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)
        }
    }

    private func rescan() async {
        isScanning = true
        let res = await LeftoverScanner.scan(ignored: LeftoverIgnoreStore.shared.all())
        items = res.items
        installedAppCount = res.installedAppCount
        scannedLocations = res.scannedLocations
        isScanning = false
    }

    private func applySelection(_ preset: SelectionPreset) {
        let vis = Set(filteredItems.map(\.id))
        for i in items.indices {
            switch preset {
            case .highConfidenceOnly: items[i].isSelected = (items[i].confidence == .high)
            case .allVisible:         if vis.contains(items[i].id) { items[i].isSelected = true }
            case .none:               items[i].isSelected = false
            }
        }
    }

    private func toggleGroup(_ group: LeftoverGroup) {
        let next = !group.allSelected
        let ids = Set(group.items.map(\.id))
        for i in items.indices where ids.contains(items[i].id) { items[i].isSelected = next }
    }

    private func toggleItem(_ item: LeftoverItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].isSelected.toggle()
    }

    private func ignoreItems(_ targets: [LeftoverItem]) {
        let paths = targets.map(\.path)
        LeftoverIgnoreStore.shared.add(paths)
        ignoredPaths = Array(LeftoverIgnoreStore.shared.all()).sorted()
        let set = Set(paths)
        items.removeAll { set.contains($0.path) }
        appState.notify("\(targets.count) 件を保護リストに追加しました 🛡")
    }

    private func setupHelper() async {
        isSettingUp = true
        defer { isSettingUp = false }
        do {
            try await helper.install()
            appState.notify("Touch ID 認証モードを有効にしました ✨")
        } catch AuthError.userCancelled {
            return
        } catch {
            appState.notify("セットアップ失敗: \(error.localizedDescription)", kind: .error)
        }
    }

    private func removeHelper() async {
        isSettingUp = true
        defer { isSettingUp = false }
        try? await helper.uninstall()
    }

    private func setupAndClean() async {
        await setupHelper()
        await executeClean(using: helper.status == .installed ? .touchID : .password)
    }

    private func startClean() {
        let targets = selectedItems
        guard !targets.isEmpty else { return }
        if LeftoverCleaner.needsPrivilege(for: targets) && helper.status != .installed {
            showSetupPrompt = true
            return
        }
        Task { await executeClean(using: .touchID) }
    }

    private func executeClean(using privilege: PrivilegeMode) async {
        let targets = selectedItems
        guard !targets.isEmpty else { return }
        isCleaning = true
        defer { isCleaning = false }

        log = ["🧹 残存ファイルの整理を開始（\(targets.count) 件）…"]
        let sum = await LeftoverCleaner.remove(items: targets, mode: removalMode, privilege: privilege, authManager: authManager) {
            log.append($0)
        }
        guard sum.outcome == .completed else {
            log.append("🚫 キャンセルされました")
            return
        }
        items.removeAll { sum.removedPaths.contains($0.path) }
        log.append("🎉 完了！ \(sum.removedCount) 件整理（\(sum.freedBytes.humanReadable) 解放）")
        appState.notify("残存ファイル \(sum.removedCount) 件を整理しました ✨")
    }
}

private struct LeftoverGroupRow: View {
    let group: LeftoverGroup
    let onToggleGroup: () -> Void
    let onToggleItem: (LeftoverItem) -> Void
    let onIgnore: ([LeftoverItem]) -> Void

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(action: onToggleGroup) {
                    Image(systemName: group.allSelected ? "checkmark.square.fill" : (group.selectedCount > 0 ? "minus.square.fill" : "square"))
                        .font(.system(size: 16))
                        .foregroundStyle(group.selectedCount > 0 ? .purple : .secondary)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(group.displayName).font(.system(size: 13, weight: .bold))
                        Text(group.confidence.rawValue)
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill((group.confidence == .high ? Color.orange : Color.yellow).opacity(0.2)))
                            .foregroundStyle(group.confidence == .high ? .orange : .yellow)
                        Text("\(group.items.count) 件")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Text(Array(Set(group.items.map { $0.category.rawValue })).sorted().joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text(group.totalBytes.humanReadable)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)

                Button { onIgnore(group.items) } label: { Image(systemName: "shield") }
                    .buttonStyle(.borderless)
                    .help("保護リストに追加")

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold())
                }
                .buttonStyle(.borderless)
            }

            if expanded {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(group.items) { item in
                        HStack(alignment: .top, spacing: 8) {
                            Button { onToggleItem(item) } label: {
                                Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(item.isSelected ? .purple : .secondary)
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(item.category.rawValue)  ·  \(item.name)").font(.caption.bold())
                                Text(item.path)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                Text(item.reason).font(.caption2).foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Text(item.sizeBytes.humanReadable).font(.system(size: 11, design: .monospaced))
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                            } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless)
                        }
                        .padding(6)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(.leading, 22)
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 12)
    }
}

private struct IgnoredItemsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var ignoredPaths: [String]
    let onChanged: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("保護リスト（スキャン対象外）", systemImage: "shield.lefthalf.filled").font(.headline)
                Spacer()
                Button("閉じる") { dismiss() }
            }
            if ignoredPaths.isEmpty {
                Text("保護リストは空です").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 160)
            } else {
                List {
                    ForEach(ignoredPaths, id: \.self) { path in
                        HStack {
                            Text(path).font(.system(.caption, design: .monospaced)).lineLimit(1)
                            Spacer()
                            Button("解除") {
                                LeftoverIgnoreStore.shared.remove(path)
                                ignoredPaths = Array(LeftoverIgnoreStore.shared.all()).sorted()
                                onChanged()
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .frame(minHeight: 200)
            }
        }
        .padding(20)
        .frame(width: 520, height: 340)
    }
}
