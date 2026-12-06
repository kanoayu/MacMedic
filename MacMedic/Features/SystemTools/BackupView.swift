import SwiftUI
import AppKit

struct BackupView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager

    @State private var destinationInfo = "取得中…"
    @State private var latestBackup = "取得中…"
    @State private var localSnapshots: [String] = []
    @State private var isLoading = true
    @State private var isRunningBackup = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    SectionHeader(
                        title: "バックアップ管理 (Time Machine)",
                        subtitle: "Time Machine の保存先・最新バックアップ日時・ローカルスナップショットを確認",
                        icon: "externaldrive.fill.badge.timemachine",
                        color: .purple
                    )
                    Spacer()
                    Button {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Label("システム設定を開く", systemImage: "gearshape")
                    }
                    .buttonStyle(.bordered)

                    Button { Task { await refresh() } } label: {
                        Label("更新", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(themeManager.currentTheme.accentColor)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Label("Time Machine ステータス", systemImage: "clock.arrow.circlepath").font(.headline)
                    Divider()
                    Text("保存先情報:").font(.caption.bold()).foregroundStyle(.secondary)
                    Text(destinationInfo).font(.system(.caption, design: .monospaced)).textSelection(.enabled)

                    Text("最新バックアップ:").font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 4)
                    Text(latestBackup).font(.system(.caption, design: .monospaced)).textSelection(.enabled)

                    HStack {
                        Spacer()
                        Button {
                            Task { await triggerBackup() }
                        } label: {
                            Label(isRunningBackup ? "開始要求中…" : "今すぐバックアップを開始", systemImage: "play.fill")
                                .bold()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                        .disabled(isRunningBackup)
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 14)

                VStack(alignment: .leading, spacing: 8) {
                    Label("APFS ローカルスナップショット (\(localSnapshots.count) 件)", systemImage: "camera.aperture")
                        .font(.headline)
                    Divider()
                    if localSnapshots.isEmpty {
                        Text("現在保存されているローカルスナップショットはありません。")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(localSnapshots, id: \.self) { snap in
                            Text(snap).font(.system(.caption, design: .monospaced))
                        }
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 14)
            }
            .padding()
        }
        .task { await refresh() }
    }

    private func refresh() async {
        isLoading = true
        async let dest = Shell.runAsync("tmutil destinationinfo 2>&1")
        async let latest = Shell.runAsync("tmutil latestbackup 2>&1")
        async let snaps = Shell.runAsync("tmutil listlocalsnapshots / 2>/dev/null")

        let (d, l, s) = await (dest, latest, snaps)
        destinationInfo = d.output.isEmpty ? "未設定" : d.output
        latestBackup = l.output.isEmpty ? "バックアップ履歴なし" : l.output
        localSnapshots = s.output.split(separator: "\n").map(String.init).filter { $0.contains("com.apple.TimeMachine") }
        isLoading = false
    }

    private func triggerBackup() async {
        isRunningBackup = true
        let res = await Shell.runAsync("tmutil startbackup 2>&1")
        isRunningBackup = false
        if res.succeeded {
            appState.notify("Time Machine バックアップを開始しました ✨")
        } else {
            appState.notify("開始できませんでした（保存先を確認してください）", kind: .warning)
        }
    }
}
