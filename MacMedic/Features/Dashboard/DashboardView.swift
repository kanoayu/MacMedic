import SwiftUI
import AppKit

struct DashboardView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager
    @EnvironmentObject var permissionManager: PermissionManager
    @EnvironmentObject var authManager: AuthorizationManager

    @State private var healthScore: Int = 95
    @State private var freeSpaceBytes: Int64 = 0
    @State private var totalSpaceBytes: Int64 = 0
    @State private var junkEstimateBytes: Int64 = 0
    @State private var isScanning = false
    @State private var isOptimizing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heroHeader
                if !permissionManager.hasFullDiskAccess {
                    fdaWarningCard
                }
                topMetricsGrid
                Text("クイックアクセス").font(.headline).padding(.top, 4)
                shortcutGrid
                tipCard
            }
            .padding()
        }
        .task {
            await refreshOverview()
        }
    }

    // MARK: - Hero Header

    private var heroHeader: some View {
        HStack(spacing: 16) {
            if let icon = NSImage(named: "AppIcon") {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 66, height: 66)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: themeManager.currentTheme.accentColor.opacity(0.28), radius: 8, x: 0, y: 3)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("MacMedic スマートヘルスケア")
                        .font(.title.bold())
                    Text("v\(AppState.versionNumber)")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(themeManager.currentTheme.accentColor.opacity(0.18)))
                        .foregroundStyle(themeManager.currentTheme.accentColor)
                }
                Text("一時ファイルの徹底削除からハードウェア寿命診断・アプリ自動更新までワンストップで管理")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Menu {
                ForEach(AppTheme.allCases) { theme in
                    Button {
                        themeManager.currentTheme = theme
                    } label: {
                        HStack {
                            Text(theme.displayName)
                            if themeManager.currentTheme == theme {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Label(themeManager.currentTheme.displayName, systemImage: "paintpalette.fill")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
        }
        .padding(18)
        .liquidGlassCard(cornerRadius: 18)
    }

    // MARK: - FDA Warning

    private var fdaWarningCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("フルディスクアクセス権限が未設定です")
                    .font(.subheadline.bold())
                Text("ブラウザキャッシュや保護された残存ファイルまで漏れなくお掃除するために設定をおすすめします。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("設定ガイドを開く") {
                appState.showFullDiskAccessSheet = true
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.small)
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 14)
    }

    // MARK: - Top 3 Cards

    private var topMetricsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
            VStack(spacing: 8) {
                Text("総合コンディション")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.15), lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: CGFloat(healthScore) / 100.0)
                        .stroke(themeManager.currentTheme.accentColor, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(healthScore)")
                            .font(.system(size: 26, weight: .black, design: .rounded))
                        Text("SCORE").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 78, height: 78)

                Text(healthScore >= 90 ? "とても快調です ✨" : "クリーンアップ推奨 💡")
                    .font(.caption.bold())
                    .foregroundStyle(themeManager.currentTheme.accentColor)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .liquidGlassCard(cornerRadius: 14)

            VStack(alignment: .leading, spacing: 8) {
                Label("ストレージ空き容量", systemImage: "internaldrive.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.green)

                Text(freeSpaceBytes > 0 ? freeSpaceBytes.humanReadable : "計測中…")
                    .font(.system(size: 25, weight: .black, design: .rounded))

                Text("全体容量 \(totalSpaceBytes.humanReadable)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("容量の内訳を見る →") {
                    appState.selectedSection = .storage
                }
                .font(.caption.bold())
                .buttonStyle(.plain)
                .foregroundStyle(.green)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)

            VStack(alignment: .leading, spacing: 8) {
                Label("一時ファイル＆キャッシュ", systemImage: "bolt.horizontal.circle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.orange)

                HStack(spacing: 6) {
                    Text(isScanning ? "高速計測中…" : junkEstimateBytes.humanReadable)
                        .font(.system(size: 25, weight: .black, design: .rounded))
                    if isScanning { ProgressView().controlSize(.small) }
                }

                Text("不要な一時データと非稼働メモリを一括解放")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    Task { await runQuickOptimize() }
                } label: {
                    Label(isOptimizing ? "快適化を実行中…" : "ワンクリック快適化", systemImage: "sparkles")
                        .bold()
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(themeManager.currentTheme.accentColor)
                .disabled(isOptimizing || isScanning)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)
        }
    }

    // MARK: - Shortcut Cards

    private var shortcutGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            ShortcutCard(title: "キャッシュ・一時ファイル削除", subtitle: "Darwin一時領域・ブラウザ・アプリキャッシュを徹底削除", icon: "bolt.horizontal.circle.fill", color: .orange) {
                appState.selectedSection = .cache
            }
            ShortcutCard(title: "残存ファイル削除", subtitle: "アンインストール済みアプリの残骸・孤立起動項目を整理", icon: "folder.badge.minus", color: .purple) {
                appState.selectedSection = .leftovers
            }
            ShortcutCard(title: "完全アンインストーラー", subtitle: "不要なアプリを関連設定ごと綺麗に削除", icon: "trash.circle.fill", color: .red) {
                appState.selectedSection = .uninstaller
            }
            ShortcutCard(title: "Intel専用アプリ検出", subtitle: "Rosetta縮小に向けて x86_64 専用アプリを高速抽出", icon: "cpu.fill", color: .indigo) {
                appState.selectedSection = .intelApps
            }
            ShortcutCard(title: "アプリアップデート", subtitle: "App Store 外で入れたアプリを署名検証付きで自動更新", icon: "arrow.triangle.2.circlepath.circle.fill", color: .teal) {
                appState.selectedSection = .appUpdate
            }
            ShortcutCard(title: "S.M.A.R.T. ストレージ診断", subtitle: "SSD / HDD の寿命残量・TBW・I/Oエラーを確認", icon: "waveform.path.ecg.rectangle.fill", color: .cyan) {
                appState.selectedSection = .smartCheck
            }
            ShortcutCard(title: "内蔵バッテリー健康度", subtitle: "最大容量・設計容量比較・サイクル寿命・給電出力を確認", icon: "battery.100percent.bolt", color: .green) {
                appState.selectedSection = .batteryHealth
            }
            ShortcutCard(title: "macOS インストーラー作成", subtitle: "Apple公式CDNから最新ビルド取得＆起動USBメディア作成", icon: "arrow.down.circle.fill", color: .blue) {
                appState.selectedSection = .installer
            }
        }
    }

    private var tipCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "stethoscope.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(themeManager.currentTheme.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("MacMedic メンテナンスのコツ")
                    .font(.subheadline.bold())
                Text("アプリをゴミ箱へ捨てたあとは「残存ファイル削除」を実行し、月1回「S.M.A.R.T.診断」と「Time Machineバックアップ」を確認しておくと万が一のトラブルでも安心です！")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 14)
    }

    // MARK: - Actions

    private func refreshOverview() async {
        isScanning = true
        permissionManager.checkPermissions()

        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/") {
            totalSpaceBytes = (attrs[.systemSize] as? NSNumber)?.int64Value ?? 0
            freeSpaceBytes = (attrs[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        }

        junkEstimateBytes = await CacheCleanerEngine.quickEstimateBytes()
        healthScore = junkEstimateBytes > 3_000_000_000 ? 86 : 96
        isScanning = false
    }

    private func runQuickOptimize() async {
        isOptimizing = true
        appState.notify("ワンクリック快適化を実行中…")

        let quickCats = CacheCleanerEngine.defaultCategories().filter {
            $0.id == "temp_files" || $0.id == "user_app_caches"
        }.map { item -> CacheCategoryItem in
            var copy = item
            // ワンクリック最適化ではパスワードプロンプトを出さずにユーザー領域を高速掃除
            copy = CacheCategoryItem(
                id: item.id, name: item.name, subtitle: item.subtitle, icon: item.icon, accentHex: item.accentHex,
                targets: item.targets.filter { $0.scope != .systemContents },
                sizeBytes: item.sizeBytes, isScanning: false, isSelected: true
            )
            return copy
        }

        let report = await CacheCleanerEngine.cleanSelected(
            categories: quickCats,
            privilege: .touchID,
            authManager: authManager
        ) { _ in }

        if await CleanerHelper.shared.refreshStatus() == .installed {
            _ = try? await CleanerHelper.shared.run(.purge, reason: "非稼働メモリを解放して Mac を快適化します")
        }

        await refreshOverview()
        healthScore = 99
        isOptimizing = false
        appState.notify("快適化が完了しました！（\(report.totalFreedBytes.humanReadable) 解放）✨")
    }
}

private struct ShortcutCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(color.opacity(0.15))
                        .frame(width: 42, height: 42)
                    Image(systemName: icon)
                        .font(.system(size: 20))
                        .foregroundStyle(color)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .liquidGlassCard(cornerRadius: 12)
        }
        .buttonStyle(.plain)
    }
}
