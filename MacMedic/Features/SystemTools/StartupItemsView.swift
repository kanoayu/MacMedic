import SwiftUI
import AppKit

enum StartupDomain: String, Sendable {
    case userAgent   = "ユーザー起動エージェント"
    case systemAgent = "システム起動エージェント"
    case daemon      = "システムデーモン"
}

struct StartupEntry: Identifiable, Sendable {
    var id: String { path }
    let label: String
    let program: String
    let path: String
    let domain: StartupDomain
    let targetExists: Bool
}

struct StartupItemsView: View {
    @EnvironmentObject var themeManager: ThemeManager

    @State private var items: [StartupEntry] = []
    @State private var searchText = ""
    @State private var isLoading = true

    private var filtered: [StartupEntry] {
        guard !searchText.isEmpty else { return items }
        return items.filter {
            $0.label.localizedCaseInsensitiveContains(searchText)
                || $0.program.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    SectionHeader(
                        title: "起動項目管理 (LaunchAgents / Daemons)",
                        subtitle: "Mac起動時に自動実行されるバックグラウンドサービスの一覧と整合性確認",
                        icon: "power.circle.fill",
                        color: .yellow
                    )
                    Spacer()
                    Button {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Label("ログイン項目設定", systemImage: "gearshape")
                    }
                    .buttonStyle(.bordered)

                    Button { Task { await load() } } label: {
                        Label("再読込", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(themeManager.currentTheme.accentColor)
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("ラベルまたはプログラムパスで検索…", text: $searchText).textFieldStyle(.plain)
                }
                .padding(8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))

                if isLoading {
                    HStack { Spacer(); ProgressView("起動項目を読み込み中…"); Spacer() }.padding(36)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(filtered, id: \.id) { (item: StartupEntry) in
                            StartupEntryRow(item: item)
                        }
                    }
                }
            }
            .padding()
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        let found = await Task.detached(priority: .userInitiated) {
            let home = NSHomeDirectory()
            let dirs: [(String, StartupDomain)] = [
                ("\(home)/Library/LaunchAgents", .userAgent),
                ("/Library/LaunchAgents", .systemAgent),
                ("/Library/LaunchDaemons", .daemon),
            ]
            let fm = FileManager.default
            var list: [StartupEntry] = []

            for (dir, dom) in dirs {
                guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
                for f in files where f.hasSuffix(".plist") {
                    let full = (dir as NSString).appendingPathComponent(f)
                    let dict = NSDictionary(contentsOfFile: full)
                    let label = (dict?["Label"] as? String) ?? (f as NSString).deletingPathExtension
                    let prog = (dict?["ProgramArguments"] as? [String])?.first
                        ?? (dict?["Program"] as? String)
                        ?? "—"
                    let exists = prog == "—" || fm.fileExists(atPath: prog)
                    list.append(StartupEntry(label: label, program: prog, path: full, domain: dom, targetExists: exists))
                }
            }
            return list.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
        }.value
        items = found
        isLoading = false
    }
}

private struct StartupEntryRow: View {
    let item: StartupEntry

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.targetExists ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(item.targetExists ? .green : .orange)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.label).font(.system(size: 13, weight: .bold)).lineLimit(1)
                    Text(item.domain.rawValue)
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                }
                Text(item.program)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(item.targetExists ? Color.secondary : Color.orange)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("plistをFinderで表示")
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 12)
    }
}
