import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SysInfoSection: Identifiable {
    let id = UUID()
    let title: String
    let icon: String
    let color: Color
    let rows: [(String, String)]
}

struct SysInfoView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager

    @State private var sections: [SysInfoSection] = []
    @State private var reportText = ""
    @State private var isLoading = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    SectionHeader(
                        title: "システム総合情報レポート",
                        subtitle: "OS・Apple Silicon / CPU・メモリ・GPU・開発環境の構成一覧とテキスト出力",
                        icon: "info.circle.fill",
                        color: .gray
                    )
                    Spacer()
                    Button { saveReport() } label: {
                        Label("レポートを保存", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .disabled(sections.isEmpty)

                    Button { Task { await load() } } label: {
                        Label("更新", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(themeManager.currentTheme.accentColor)
                }

                if isLoading {
                    HStack { Spacer(); ProgressView("システム構成を取得中…"); Spacer() }.padding(40)
                } else {
                    ForEach(sections) { sec in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(sec.title, systemImage: sec.icon)
                                .font(.headline)
                                .foregroundStyle(sec.color)
                            Divider()
                            ForEach(Array(sec.rows.enumerated()), id: \.offset) { _, row in
                                HStack(alignment: .top, spacing: 10) {
                                    Text(row.0)
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 150, alignment: .leading)
                                    Text(row.1)
                                        .font(.system(.caption, design: .monospaced))
                                        .textSelection(.enabled)
                                    Spacer()
                                }
                            }
                        }
                        .padding(16)
                        .liquidGlassCard(cornerRadius: 14)
                    }
                }
            }
            .padding()
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        async let osVer   = Shell.runAsync("sw_vers 2>/dev/null")
        async let cpu     = Shell.runAsync("sysctl -n machdep.cpu.brand_string 2>/dev/null")
        async let cores   = Shell.runAsync("sysctl -n hw.ncpu 2>/dev/null")
        async let mem     = Shell.runAsync("sysctl -n hw.memsize 2>/dev/null")
        async let uptime  = Shell.runAsync("uptime 2>/dev/null")
        async let gpu     = Shell.runAsync("system_profiler SPDisplaysDataType 2>/dev/null | grep -E 'Chipset|Total Number of Cores|Resolution' | head -6")
        async let xcode   = Shell.runAsync("xcodebuild -version 2>/dev/null | head -2")
        async let swiftV  = Shell.runAsync("swift --version 2>/dev/null | head -1")
        async let gitV    = Shell.runAsync("git --version 2>/dev/null")

        let r = await (osVer, cpu, cores, mem, uptime, gpu, xcode, swiftV, gitV)
        let memStr = (Int64(r.3.output) ?? 0).humanReadable

        let built: [SysInfoSection] = [
            SysInfoSection(title: "macOS システム", icon: "apple.logo", color: .primary, rows: [
                ("OS バージョン", r.0.output),
                ("システム稼働時間", r.4.output),
            ]),
            SysInfoSection(title: "プロセッサ ＆ メモリ", icon: "cpu.fill", color: .blue, rows: [
                ("プロセッサ", r.1.output),
                ("論理コア数", "\(r.2.output) コア"),
                ("物理メモリ合計", memStr),
            ]),
            SysInfoSection(title: "グラフィックス ＆ ディスプレイ", icon: "display", color: .purple, rows: [
                ("GPU / 解像度", r.5.output.isEmpty ? "N/A" : r.5.output),
            ]),
            SysInfoSection(title: "開発ツール環境", icon: "hammer.fill", color: .indigo, rows: [
                ("Xcode", r.6.output.isEmpty ? "未導入" : r.6.output),
                ("Swift", r.7.output.isEmpty ? "—" : r.7.output),
                ("Git", r.8.output.isEmpty ? "—" : r.8.output),
            ]),
        ]

        sections = built
        reportText = built.map { s in
            "=== \(s.title) ===\n" + s.rows.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
        }.joined(separator: "\n\n")
        isLoading = false
    }

    private func saveReport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "MacMedic-SystemInfo.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? reportText.write(to: url, atomically: true, encoding: .utf8)
        appState.notify("システム情報レポートを保存しました ✨")
    }
}
