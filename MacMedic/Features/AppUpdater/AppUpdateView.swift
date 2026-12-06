import SwiftUI
import AppKit

struct AppUpdateView: View {
    @EnvironmentObject var themeManager: ThemeManager
    @ObservedObject private var updater = AppUpdateManager.shared

    @State private var showUpToDate = false
    @State private var showUnsupported = false
    @State private var showLog = false

    private var upToDateApps: [UpdatableApp] {
        let pending = Set(updater.updates.map(\.id))
        return updater.trackedApps.filter { !pending.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionHeader(
                    title: "アプリ自動アップデート",
                    subtitle: "Mac App Store 以外で入手したアプリ（Sparkle・Electron・Homebrew）を安全に一括更新",
                    icon: "arrow.triangle.2.circlepath.circle.fill",
                    color: .teal
                )

                summaryCard
                settingsCard

                if !updater.updates.isEmpty {
                    Text("利用可能なアップデート").font(.headline)
                    ForEach(updater.updates) { update in
                        UpdateItemCard(
                            update: update,
                            state: updater.states[update.id] ?? .idle,
                            onInstall: { Task { await updater.install(update, trigger: .manual) } },
                            onSkip: { updater.skip(update) }
                        )
                    }
                }

                extraSections
            }
            .padding()
        }
        .task {
            if updater.lastCheck == nil || updater.trackedApps.isEmpty {
                await updater.check(trigger: .manual)
            }
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if updater.isChecking {
                    ProgressView().frame(width: 30, height: 30)
                } else {
                    Image(systemName: updater.updates.isEmpty ? "checkmark.seal.fill" : "arrow.down.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(updater.updates.isEmpty ? .green : .orange)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(updater.statusText).font(.headline)
                    if let d = updater.lastCheck {
                        Text("最終チェック: \(d.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            HStack(spacing: 10) {
                pill("更新対応アプリ", "\(updater.trackedApps.count)", .teal)
                pill("アップデートあり", "\(updater.updates.count)", .orange)
                pill("非対応アプリ", "\(updater.unsupportedApps.count)", .secondary)
            }

            HStack {
                Button {
                    Task { await updater.check(trigger: .manual) }
                } label: {
                    Label(updater.isChecking ? "確認中…" : "今すぐチェック", systemImage: "arrow.clockwise")
                }
                .disabled(updater.isChecking || updater.isInstallingAll)

                Spacer()

                Button {
                    Task { await updater.installAll(trigger: .manual) }
                } label: {
                    Label(updater.isInstallingAll ? "一括更新中…" : "すべて更新", systemImage: "square.and.arrow.down.on.square.fill")
                        .bold()
                }
                .buttonStyle(.borderedProminent)
                .tint(themeManager.currentTheme.accentColor)
                .disabled(updater.updates.isEmpty || updater.isChecking || updater.isInstallingAll)
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func pill(_ title: String, _ val: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(val).font(.system(size: 19, weight: .bold)).foregroundStyle(color)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("自動チェック・インストール設定", systemImage: "gearshape.fill")
                .font(.subheadline.bold())

            Picker("チェック頻度", selection: $updater.schedule) {
                ForEach(CheckSchedule.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            Picker("検出時の動作", selection: $updater.installPolicy) {
                ForEach(InstallPolicy.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(updater.schedule == .manual)

            Text("🔒 Ed25519 署名・SHA-512・Apple codesign (Team ID) を検証してから置き換えます。自動更新時は起動中アプリを安全にスキップします。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !updater.skippedVersions.isEmpty {
                HStack {
                    Text("スキップ中のバージョン: \(updater.skippedVersions.count) 件").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("スキップ解除") {
                        updater.clearSkipped()
                        Task { await updater.check(trigger: .manual) }
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
    }

    @ViewBuilder
    private var extraSections: some View {
        if !upToDateApps.isEmpty {
            DisclosureGroup("最新の状態のアプリ（\(upToDateApps.count)）", isExpanded: $showUpToDate) {
                VStack(spacing: 6) {
                    ForEach(upToDateApps) { app in
                        HStack(spacing: 10) {
                            AppIconView(path: app.path, size: 22)
                            Text(app.name).font(.caption)
                            Text(app.source.rawValue)
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.teal.opacity(0.16)))
                                .foregroundStyle(.teal)
                            Spacer()
                            Text(app.shortVersion).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.top, 6)
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)
        }

        if !updater.unsupportedApps.isEmpty {
            DisclosureGroup("自動更新非対応のアプリ（\(updater.unsupportedApps.count)）", isExpanded: $showUnsupported) {
                Text(updater.unsupportedApps.joined(separator: "、"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)
        }

        if !updater.log.isEmpty {
            DisclosureGroup("アップデートログ", isExpanded: $showLog) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(updater.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(.caption, design: .monospaced))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)
        }
    }
}

private struct UpdateItemCard: View {
    let update: AvailableUpdate
    let state: UpdateState
    let onInstall: () -> Void
    let onSkip: () -> Void

    @EnvironmentObject var themeManager: ThemeManager

    private var working: Bool {
        if case .working = state { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                AppIconView(path: update.app.path, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(update.app.name).font(.system(size: 14, weight: .bold))
                        Text(update.app.source.rawValue)
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.teal.opacity(0.18)))
                            .foregroundStyle(.teal)
                    }
                    HStack(spacing: 4) {
                        Text(update.app.shortVersion).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                        Text(update.newVersion).bold().foregroundStyle(themeManager.currentTheme.accentColor)
                        if update.sizeBytes > 0 {
                            Text("· \(update.sizeBytes.humanReadable)").foregroundStyle(.secondary)
                        }
                    }
                    .font(.system(size: 12, design: .monospaced))
                }
                Spacer()
                if let notes = update.releaseNotesURL, let url = URL(string: notes) {
                    Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "doc.text.magnifyingglass") }
                        .buttonStyle(.borderless)
                }
                Button("スキップ", action: onSkip).controlSize(.small).disabled(working)
                Button(action: onInstall) { Text(working ? "更新中…" : "アップデート").bold() }
                    .buttonStyle(.borderedProminent)
                    .tint(themeManager.currentTheme.accentColor)
                    .controlSize(.small)
                    .disabled(working)
            }

            switch state {
            case .idle: EmptyView()
            case .working(let msg):
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text(msg).font(.caption).foregroundStyle(.secondary) }
                    .padding(.leading, 52)
            case .done:
                Label("更新完了！", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green).padding(.leading, 52)
            case .failed(let msg):
                Label(msg, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red).padding(.leading, 52)
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 12)
    }
}
