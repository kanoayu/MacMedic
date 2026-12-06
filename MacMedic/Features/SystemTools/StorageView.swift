import SwiftUI
import AppKit

struct StorageCategoryStat: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let path: String
    let bytes: Int64
    let colorName: String
}

struct LargeFileEntry: Identifiable, Sendable {
    var id: String { path }
    let path: String
    let bytes: Int64
    var name: String { (path as NSString).lastPathComponent }
}

enum StorageTab: String, CaseIterable, Identifiable {
    case categories = "フォルダ別内訳"
    case largeFiles = "大容量ファイル (100MB以上)"

    var id: String { rawValue }
}

struct StorageView: View {
    @EnvironmentObject var themeManager: ThemeManager

    @State private var categories: [StorageCategoryStat] = []
    @State private var largeFiles: [LargeFileEntry] = []
    @State private var totalBytes: Int64 = 0
    @State private var freeBytes: Int64 = 0
    @State private var tab: StorageTab = .categories
    @State private var isScanning = false

    private var usedBytes: Int64 { max(0, totalBytes - freeBytes) }
    private var usedRatio: Double { totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) : 0 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    SectionHeader(
                        title: "ストレージ容量分析",
                        subtitle: "ディスク使用状況とホームフォルダ内の大容量ファイルを高速可視化",
                        icon: "chart.pie.fill",
                        color: .mint
                    )
                    Spacer()
                    Button { Task { await scan() } } label: {
                        Label(isScanning ? "分析中…" : "再スキャン", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(themeManager.currentTheme.accentColor)
                    .disabled(isScanning)
                }

                usageBarCard

                Picker("表示", selection: $tab) {
                    ForEach(StorageTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                if isScanning {
                    HStack { Spacer(); ProgressView("フォルダサイズと大容量ファイルを解析中…"); Spacer() }.padding(36)
                } else if tab == .categories {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(categories) { item in
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 4).fill(color(for: item.colorName)).frame(width: 8, height: 38)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).font(.system(size: 13, weight: .bold))
                                    Text(item.bytes.humanReadable).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    NSWorkspace.shared.open(URL(fileURLWithPath: item.path))
                                } label: {
                                    Image(systemName: "folder")
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(12)
                            .liquidGlassCard(cornerRadius: 12)
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        if largeFiles.isEmpty {
                            Text("100MB以上のファイルは見つかりませんでした ✨")
                                .font(.caption).foregroundStyle(.secondary).padding()
                        } else {
                            ForEach(largeFiles) { file in
                                HStack {
                                    Image(systemName: "doc.fill").foregroundStyle(.mint)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(file.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                        Text(file.path).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    Text(file.bytes.humanReadable).font(.system(size: 12, weight: .bold, design: .monospaced))
                                    Button {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
                                    } label: {
                                        Image(systemName: "magnifyingglass")
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(10)
                                .liquidGlassCard(cornerRadius: 10)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .task { await scan() }
    }

    private var usageBarCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("メインボリューム使用量").font(.headline)
                Spacer()
                Text("使用中 \(usedBytes.humanReadable) / 全体 \(totalBytes.humanReadable)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 7).fill(Color.secondary.opacity(0.18))
                    RoundedRectangle(cornerRadius: 7)
                        .fill(usedRatio > 0.85 ? Color.red : Color.mint)
                        .frame(width: geo.size.width * min(1, usedRatio))
                }
            }
            .frame(height: 14)
            Text("空き容量: \(freeBytes.humanReadable)")
                .font(.caption.bold()).foregroundStyle(.mint)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func color(for key: String) -> Color {
        switch key {
        case "blue": return .blue
        case "green": return .green
        case "orange": return .orange
        case "pink": return .pink
        case "purple": return .purple
        case "red": return .red
        case "cyan": return .cyan
        default: return .yellow
        }
    }

    private func scan() async {
        isScanning = true
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/") {
            totalBytes = (attrs[.systemSize] as? NSNumber)?.int64Value ?? 0
            freeBytes = (attrs[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        }

        let home = NSHomeDirectory()
        let targets = [
            ("アプリケーション", "/Applications", "blue"),
            ("ダウンロード", "\(home)/Downloads", "orange"),
            ("書類 (Documents)", "\(home)/Documents", "green"),
            ("ライブラリ (~/Library)", "\(home)/Library", "cyan"),
            ("ムービー", "\(home)/Movies", "red"),
            ("ピクチャ", "\(home)/Pictures", "pink"),
            ("ミュージック", "\(home)/Music", "purple"),
            ("デスクトップ", "\(home)/Desktop", "yellow"),
        ]

        async let catTask: [StorageCategoryStat] = Task.detached(priority: .userInitiated) {
            await withTaskGroup(of: StorageCategoryStat.self) { group in
                for (name, path, col) in targets {
                    group.addTask {
                        let b = CacheCleanerEngine.fastEntrySize(atPath: path)
                        return StorageCategoryStat(name: name, path: path, bytes: b, colorName: col)
                    }
                }
                var list: [StorageCategoryStat] = []
                for await item in group { list.append(item) }
                return list.sorted { $0.bytes > $1.bytes }
            }
        }.value

        async let largeTask: [LargeFileEntry] = Task.detached(priority: .utility) {
            let res = await Shell.runAsync("mdfind -onlyin \(Shell.quote(home)) 'kMDItemFSSize >= 104857600' 2>/dev/null | head -60")
            let fm = FileManager.default
            var entries: [LargeFileEntry] = []
            for line in res.output.split(separator: "\n") {
                let p = String(line)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &isDir), !isDir.boolValue else { continue }
                let sz = (try? fm.attributesOfItem(atPath: p)[.size] as? NSNumber)?.int64Value ?? 0
                if sz >= 104_857_600 {
                    entries.append(LargeFileEntry(path: p, bytes: sz))
                }
            }
            return Array(entries.sorted { $0.bytes > $1.bytes }.prefix(30))
        }.value

        let (c, l) = await (catTask, largeTask)
        categories = c
        largeFiles = l
        isScanning = false
    }
}
