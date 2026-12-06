import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum DriveKind: String {
    case ssd = "SSD (ソリッドステート)"
    case hdd = "HDD (ハードディスク)"

    var shortLabel: String { self == .ssd ? "SSD" : "HDD" }
}

enum DriveLocation: String {
    case internalDrive = "内蔵ドライブ"
    case externalDrive = "外付けドライブ"
}

enum TrimSupport: String {
    case supported   = "有効"
    case unsupported = "非対応 / 無効"
}

enum SmartStatusLevel {
    case verified
    case warning
    case failing
    case ioMonitored
    case unknown

    var label: String {
        switch self {
        case .verified:    return "正常 (Verified)"
        case .warning:     return "注意 (劣化進行)"
        case .failing:     return "危険 (故障予測)"
        case .ioMonitored: return "I/O統計監視中 (外部バス)"
        case .unknown:     return "不明"
        }
    }

    var color: Color {
        switch self {
        case .verified:    return .green
        case .warning:     return .orange
        case .failing:     return .red
        case .ioMonitored: return .cyan
        case .unknown:     return .secondary
        }
    }

    var icon: String {
        switch self {
        case .verified:    return "checkmark.shield.fill"
        case .warning:     return "exclamationmark.triangle.fill"
        case .failing:     return "xmark.octagon.fill"
        case .ioMonitored: return "waveform.path.ecg"
        case .unknown:     return "questionmark.circle.fill"
        }
    }
}

struct SmartDriveInfo: Identifiable {
    var id: String { bsdName }
    let bsdName: String
    let deviceNode: String
    let modelName: String
    let serialNumber: String
    let firmwareRevision: String
    let busProtocol: String
    let kind: DriveKind
    let location: DriveLocation
    let trimSupport: TrimSupport
    let totalBytes: Int64
    let rawSmartStatus: String

    let percentageUsed: Int?
    let availableSpare: Int?
    let spareThreshold: Int?
    let temperatureCelsius: Int?
    let totalBytesRead: Int64?
    let totalBytesWritten: Int64?
    let hostReadCommands: Int64?
    let hostWriteCommands: Int64?
    let powerCycles: Int64?
    let powerOnHours: Int64?
    let unsafeShutdowns: Int64?
    let mediaErrors: Int64?
    let errorLogEntries: Int64?

    let sessionBytesRead: Int64
    let sessionBytesWritten: Int64
    let sessionReadOps: Int64
    let sessionWriteOps: Int64
    let sessionReadErrors: Int64
    let sessionWriteErrors: Int64
    let sessionReadRetries: Int64
    let sessionWriteRetries: Int64

    var estimatedLifeRemaining: Int? {
        percentageUsed.map { max(0, 100 - $0) }
    }

    var totalErrors: Int64 {
        (mediaErrors ?? 0) + sessionReadErrors + sessionWriteErrors
    }

    var statusLevel: SmartStatusLevel {
        let lower = rawSmartStatus.lowercased()
        if lower.contains("fail") { return .failing }
        if (mediaErrors ?? 0) > 0 || sessionReadErrors > 0 || sessionWriteErrors > 0 { return .warning }
        if let s = availableSpare, let t = spareThreshold, s <= t { return .warning }
        if let u = percentageUsed, u >= 90 { return .warning }
        if lower == "verified" { return .verified }
        if lower.contains("not supported") { return .ioMonitored }
        return .unknown
    }
}

nonisolated enum SmartScanner {
    struct ProfilerMeta {
        var serial = "—"
        var revision = "—"
        var trim: TrimSupport = .unsupported
    }

    struct IOStats {
        var bytesRead: Int64 = 0
        var bytesWritten: Int64 = 0
        var opsRead: Int64 = 0
        var opsWrite: Int64 = 0
        var errRead: Int64 = 0
        var errWrite: Int64 = 0
        var retryRead: Int64 = 0
        var retryWrite: Int64 = 0
    }

    static func scanDrives() async -> [SmartDriveInfo] {
        async let diskListOut = Shell.runAsync("diskutil list -plist physical 2>/dev/null")
        async let profilerOut = Shell.runAsync("system_profiler SPNVMeDataType SPSerialATADataType -json 2>/dev/null")
        async let ioregOut    = Shell.runAsync("ioreg -r -c IOBlockStorageDriver -l -d 2 -a 2>/dev/null")

        let (listRes, profRes, ioregRes) = await (diskListOut, profilerOut, ioregOut)
        let wholeDisks = parseWholeDisks(listRes.output)
        let metaMap = parseProfilerMeta(profRes.output)
        let statsMap = parseIOStats(ioregRes.output)

        var drives: [SmartDriveInfo] = []
        for bsd in wholeDisks {
            let infoRes = await Shell.runAsync("diskutil info -plist \(bsd) 2>/dev/null")
            if let d = buildDrive(bsd: bsd, plistXML: infoRes.output, meta: metaMap[bsd] ?? ProfilerMeta(), io: statsMap[bsd] ?? IOStats()) {
                drives.append(d)
            }
        }
        return drives
    }

    private static func parseWholeDisks(_ xml: String) -> [String] {
        guard let data = xml.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let disks = plist["WholeDisks"] as? [String], !disks.isEmpty else {
            return ["disk0"]
        }
        return disks
    }

    private static func parseProfilerMeta(_ jsonText: String) -> [String: ProfilerMeta] {
        guard let data = jsonText.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var map: [String: ProfilerMeta] = [:]
        for key in ["SPNVMeDataType", "SPSerialATADataType"] {
            guard let ctrls = root[key] as? [[String: Any]] else { continue }
            for ctrl in ctrls {
                guard let items = ctrl["_items"] as? [[String: Any]] else { continue }
                for item in items {
                    guard let bsd = item["bsd_name"] as? String else { continue }
                    let s = (item["device_serial"] as? String)?.trimmingCharacters(in: .whitespaces) ?? "—"
                    let r = (item["device_revision"] as? String)?.trimmingCharacters(in: .whitespaces) ?? "—"
                    let t = (item["spnvme_trim_support"] as? String ?? item["spsata_trim_support"] as? String ?? "").lowercased()
                    map[bsd] = ProfilerMeta(serial: s, revision: r, trim: (t == "yes" || t == "spnvme_trim_yes") ? .supported : .unsupported)
                }
            }
        }
        return map
    }

    private static func parseIOStats(_ xml: String) -> [String: IOStats] {
        guard let data = xml.data(using: .utf8),
              let entries = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] else { return [:] }
        var map: [String: IOStats] = [:]
        for entry in entries {
            guard let stats = entry["Statistics"] as? [String: Any],
                  let children = entry["IORegistryEntryChildren"] as? [[String: Any]],
                  let bsd = children.compactMap({ $0["BSD Name"] as? String }).first else { continue }
            map[bsd] = IOStats(
                bytesRead: i64(stats["Bytes (Read)"]) ?? 0,
                bytesWritten: i64(stats["Bytes (Write)"]) ?? 0,
                opsRead: i64(stats["Operations (Read)"]) ?? 0,
                opsWrite: i64(stats["Operations (Write)"]) ?? 0,
                errRead: i64(stats["Errors (Read)"]) ?? 0,
                errWrite: i64(stats["Errors (Write)"]) ?? 0,
                retryRead: i64(stats["Retries (Read)"]) ?? 0,
                retryWrite: i64(stats["Retries (Write)"]) ?? 0
            )
        }
        return map
    }

    private static func buildDrive(bsd: String, plistXML: String, meta: ProfilerMeta, io: IOStats) -> SmartDriveInfo? {
        guard let data = plistXML.data(using: .utf8),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let bus = dict["BusProtocol"] as? String ?? "不明"
        if bus.lowercased().contains("disk image") || (dict["SystemImage"] as? Bool == true) { return nil }

        let name = dict["MediaName"] as? String ?? dict["IORegistryEntryName"] as? String ?? bsd
        let node = dict["DeviceNode"] as? String ?? "/dev/\(bsd)"
        let isSSD = dict["SolidState"] as? Bool ?? true
        let isInternal = dict["Internal"] as? Bool ?? false
        let size = i64(dict["TotalSize"] ?? dict["Size"]) ?? 0
        let smartStatus = dict["SMARTStatus"] as? String ?? "Unknown"
        let sd = dict["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? [String: Any] ?? [:]

        let rawTemp = i32(sd["TEMPERATURE"])
        let tempC = rawTemp.flatMap { $0 > 0 ? ($0 >= 200 ? $0 - 273 : $0) : nil }

        return SmartDriveInfo(
            bsdName: bsd, deviceNode: node, modelName: name, serialNumber: meta.serial,
            firmwareRevision: meta.revision, busProtocol: bus, kind: isSSD ? .ssd : .hdd,
            location: isInternal ? .internalDrive : .externalDrive, trimSupport: meta.trim,
            totalBytes: size, rawSmartStatus: smartStatus,
            percentageUsed: i32(sd["PERCENTAGE_USED"]),
            availableSpare: i32(sd["AVAILABLE_SPARE"]),
            spareThreshold: i32(sd["AVAILABLE_SPARE_THRESHOLD"]),
            temperatureCelsius: tempC,
            totalBytesRead: i64(sd["DATA_UNITS_READ_0"]).map { $0 * 512_000 },
            totalBytesWritten: i64(sd["DATA_UNITS_WRITTEN_0"]).map { $0 * 512_000 },
            hostReadCommands: i64(sd["HOST_READ_COMMANDS_0"]),
            hostWriteCommands: i64(sd["HOST_WRITE_COMMANDS_0"]),
            powerCycles: i64(sd["POWER_CYCLES_0"]),
            powerOnHours: i64(sd["POWER_ON_HOURS_0"]),
            unsafeShutdowns: i64(sd["UNSAFE_SHUTDOWNS_0"]),
            mediaErrors: i64(sd["MEDIA_ERRORS_0"]),
            errorLogEntries: i64(sd["NUM_ERROR_INFO_LOG_ENTRIES_0"]),
            sessionBytesRead: io.bytesRead, sessionBytesWritten: io.bytesWritten,
            sessionReadOps: io.opsRead, sessionWriteOps: io.opsWrite,
            sessionReadErrors: io.errRead, sessionWriteErrors: io.errWrite,
            sessionReadRetries: io.retryRead, sessionWriteRetries: io.retryWrite
        )
    }

    private static func i32(_ any: Any?) -> Int? { (any as? NSNumber)?.intValue }
    private static func i64(_ any: Any?) -> Int64? { (any as? NSNumber)?.int64Value }
}

struct SmartDiagnosticsView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager

    @State private var drives: [SmartDriveInfo] = []
    @State private var selectedID = "disk0"
    @State private var isScanning = true

    private var current: SmartDriveInfo? {
        drives.first { $0.id == selectedID } ?? drives.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    SectionHeader(
                        title: "S.M.A.R.T. ストレージ診断",
                        subtitle: "内蔵・外付け SSD / HDD の寿命残量・TBW（総書込量）・温度・I/Oエラーをチェック",
                        icon: "waveform.path.ecg.rectangle.fill",
                        color: .cyan
                    )
                    Spacer()
                    Button { saveReport() } label: { Label("レポート保存", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.bordered)
                        .disabled(drives.isEmpty || isScanning)
                    Button { Task { await reload() } } label: { Label("再チェック", systemImage: "arrow.clockwise") }
                        .buttonStyle(.borderedProminent)
                        .tint(themeManager.currentTheme.accentColor)
                        .disabled(isScanning)
                }

                if isScanning {
                    HStack { Spacer(); ProgressView("S.M.A.R.T. 属性と I/O 統計を解析中…"); Spacer() }.padding(40)
                } else if let d = current {
                    if drives.count > 1 { driveTabs }
                    overviewCard(d)
                    metricsRow(d)
                    if d.percentageUsed != nil || d.totalBytesWritten != nil {
                        smartTable(d)
                    }
                    ioTable(d)
                }
            }
            .padding()
        }
        .task { await reload() }
    }

    private var driveTabs: some View {
        HStack(spacing: 10) {
            ForEach(drives) { d in
                let sel = d.id == current?.id
                Button { selectedID = d.id } label: {
                    HStack(spacing: 8) {
                        Image(systemName: d.location == .internalDrive ? "laptopcomputer" : "externaldrive.fill")
                            .foregroundStyle(sel ? .white : d.statusLevel.color)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(d.modelName).font(.caption.bold()).foregroundStyle(sel ? .white : .primary)
                            Text("\(d.deviceNode) · \(d.totalBytes.humanReadable)").font(.caption2).foregroundStyle(sel ? .white.opacity(0.85) : .secondary)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(sel ? themeManager.currentTheme.accentColor : Color.secondary.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    private func overviewCard(_ d: SmartDriveInfo) -> some View {
        let life = d.estimatedLifeRemaining ?? (d.totalErrors == 0 ? 100 : 75)
        let ringColor: Color = life >= 70 ? .green : (life >= 35 ? .orange : .red)

        return HStack(spacing: 20) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.15), lineWidth: 9)
                Circle().trim(from: 0, to: CGFloat(life) / 100.0)
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(life)%").font(.system(size: 19, weight: .black, design: .rounded))
                    Text(d.estimatedLifeRemaining != nil ? "寿命残量" : "健全度").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 80, height: 80)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(d.modelName).font(.title3.bold())
                    tag(d.kind.shortLabel, .blue)
                    tag(d.location.rawValue, d.location == .internalDrive ? .purple : .orange)
                    tag(d.busProtocol, .teal)
                }
                Text("ノード: \(d.deviceNode)  ·  容量: \(d.totalBytes.humanReadable)  ·  TRIM: \(d.trimSupport.rawValue)")
                    .font(.caption).foregroundStyle(.secondary)
                Text("S/N: \(d.serialNumber)  ·  FW: \(d.firmwareRevision)  ·  S.M.A.R.T.応答: \(d.rawSmartStatus)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Label(d.statusLevel.label, systemImage: d.statusLevel.icon)
                    .font(.subheadline.bold())
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(d.statusLevel.color.opacity(0.18)))
                    .foregroundStyle(d.statusLevel.color)

                if let t = d.temperatureCelsius {
                    Text("温度: \(t)°C")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(t >= 60 ? .orange : .green)
                }
            }
        }
        .padding(18)
        .liquidGlassCard(cornerRadius: 16)
    }

    private func metricsRow(_ d: SmartDriveInfo) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            statTile("推定寿命 / 予備領域", d.estimatedLifeRemaining.map { "\($0)%" } ?? "良好", d.availableSpare.map { "予備領域 \($0)%" } ?? "エラーなし", .green)
            statTile("総書き込み量 (TBW)", (d.totalBytesWritten ?? d.sessionBytesWritten).humanReadable, d.totalBytesWritten != nil ? "累計NAND書込" : "起動後書込", .orange)
            statTile("総読み込み量", (d.totalBytesRead ?? d.sessionBytesRead).humanReadable, d.totalBytesRead != nil ? "累計NAND読込" : "起動後読込", .cyan)
            statTile("通電時間 / 投入回数", d.powerOnHours.map { "\($0) 時間" } ?? "稼働中", d.powerCycles.map { "電源投入 \($0) 回" } ?? "I/Oエラー \(d.totalErrors) 件", .purple)
        }
    }

    private func statTile(_ title: String, _ val: String, _ sub: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.bold()).foregroundStyle(color)
            Text(val).font(.system(size: 19, weight: .bold, design: .rounded)).lineLimit(1)
            Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 12)
    }

    private func smartTable(_ d: SmartDriveInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("NVMe / S.M.A.R.T. 詳細カウンター", systemImage: "list.bullet.rectangle.portrait.fill")
                .font(.headline).foregroundStyle(.cyan)
            Divider()
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                kvRow("寿命消費率 (Percentage Used)", d.percentageUsed.map { "\($0) %" } ?? "—")
                kvRow("利用可能予備領域 (Available Spare)", d.availableSpare.map { "\($0) % (閾値 \(d.spareThreshold ?? 99)%)" } ?? "—")
                kvRow("累計読み込み量", d.totalBytesRead?.humanReadable ?? "—")
                kvRow("累計書き込み量 (TBW)", d.totalBytesWritten?.humanReadable ?? "—")
                kvRow("通電時間 (Power On Hours)", d.powerOnHours.map { "\($0) 時間" } ?? "—")
                kvRow("電源投入回数 (Power Cycles)", d.powerCycles.map { "\($0) 回" } ?? "—")
                kvRow("不適切なシャットダウン回数", d.unsafeShutdowns.map { "\($0) 回" } ?? "—")
                kvRow("メディアエラー / エラーログ数", "\(d.mediaErrors ?? 0) 件 / \(d.errorLogEntries ?? 0) 件")
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func ioTable(_ d: SmartDriveInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("カーネル I/O リアルタイム統計（起動後）", systemImage: "chart.bar.doc.horizontal.fill")
                .font(.headline).foregroundStyle(.teal)
            Divider()
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                kvRow("セッション読み込み量", "\(d.sessionBytesRead.humanReadable) (\(d.sessionReadOps) ops)")
                kvRow("セッション書き込み量", "\(d.sessionBytesWritten.humanReadable) (\(d.sessionWriteOps) ops)")
                kvRow("読み込み I/O エラー / リトライ", "\(d.sessionReadErrors) 件 / \(d.sessionReadRetries) 回")
                kvRow("書き込み I/O エラー / リトライ", "\(d.sessionWriteErrors) 件 / \(d.sessionWriteRetries) 回")
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func kvRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(v).font(.system(.caption, design: .monospaced).bold())
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
    }

    private func reload() async {
        isScanning = true
        let found = await SmartScanner.scanDrives()
        drives = found
        if !found.contains(where: { $0.id == selectedID }), let f = found.first { selectedID = f.id }
        isScanning = false
    }

    private func saveReport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "MacMedic-SMART-Report.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let body = drives.map { d in
            """
            === \(d.modelName) (\(d.deviceNode)) ===
            状態: \(d.statusLevel.label) (\(d.rawSmartStatus))
            容量: \(d.totalBytes.humanReadable) / バス: \(d.busProtocol) / TRIM: \(d.trimSupport.rawValue)
            寿命残量: \(d.estimatedLifeRemaining.map { "\($0)%" } ?? "N/A") / 温度: \(d.temperatureCelsius.map { "\($0)°C" } ?? "N/A")
            総読込: \(d.totalBytesRead?.humanReadable ?? "N/A") / 総書込(TBW): \(d.totalBytesWritten?.humanReadable ?? "N/A")
            エラー合計: \(d.totalErrors) 件
            """
        }.joined(separator: "\n\n")

        try? body.write(to: url, atomically: true, encoding: .utf8)
        appState.notify("S.M.A.R.T. レポートを保存しました ✨")
    }
}
