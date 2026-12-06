import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum BatteryPresence {
    case installed
    case notInstalled
}

enum BatteryCondition {
    case normal
    case warning
    case serviceRecommended

    var label: String {
        switch self {
        case .normal:             return "正常 (Normal)"
        case .warning:            return "やや劣化 (80%未満)"
        case .serviceRecommended: return "修理サービス推奨"
        }
    }

    var color: Color {
        switch self {
        case .normal:             return .green
        case .warning:            return .orange
        case .serviceRecommended: return .red
        }
    }

    var icon: String {
        switch self {
        case .normal:             return "checkmark.seal.fill"
        case .warning:            return "exclamationmark.triangle.fill"
        case .serviceRecommended: return "wrench.and.screwdriver.fill"
        }
    }
}

enum PowerSourceState {
    case charging
    case fullOnAC
    case connectedAC
    case onBattery

    var label: String {
        switch self {
        case .charging:    return "充電中 ⚡️"
        case .fullOnAC:    return "フル充電済み（電源接続中）🔌"
        case .connectedAC: return "電源アダプタ接続中 🔌"
        case .onBattery:   return "バッテリー駆動中 🔋"
        }
    }
}

struct BatteryDiagnosis {
    let presence: BatteryPresence
    let condition: BatteryCondition
    let conditionRaw: String
    let stateOfCharge: Int
    let systemMaxCapacityPercent: Int
    let designCapacityMah: Int
    let rawMaxCapacityMah: Int
    let nominalCapacityMah: Int
    let currentCapacityMah: Int
    let cycleCount: Int
    let designCycleLimit: Int
    let voltageMV: Int
    let amperageMA: Int
    let powerSource: PowerSourceState
    let adapterWatts: Int?
    let adapterDescription: String
    let systemLoadMW: Int?
    let deviceName: String
    let serialNumber: String
    let firmwareVersion: String

    var rawHealthPercent: Double {
        guard designCapacityMah > 0 else { return Double(systemMaxCapacityPercent) }
        return min(100.0, (Double(rawMaxCapacityMah) / Double(designCapacityMah)) * 100.0)
    }

    var nominalHealthPercent: Double {
        guard designCapacityMah > 0 else { return Double(systemMaxCapacityPercent) }
        return min(100.0, (Double(nominalCapacityMah) / Double(designCapacityMah)) * 100.0)
    }

    var cycleProgress: Double {
        guard designCycleLimit > 0 else { return 0 }
        return min(1.0, Double(cycleCount) / Double(designCycleLimit))
    }

    var remainingCycles: Int { max(0, designCycleLimit - cycleCount) }
    var voltageVolts: Double { Double(voltageMV) / 1000.0 }
}

nonisolated enum BatteryScanner {
    static func scan() async -> BatteryDiagnosis {
        async let ioregOut = Shell.runAsync("ioreg -rd1 -c AppleSmartBattery -a 2>/dev/null")
        async let profOut  = Shell.runAsync("system_profiler SPPowerDataType -json 2>/dev/null")
        let (ioRes, prRes) = await (ioregOut, profOut)

        guard let ioData = ioRes.output.data(using: .utf8),
              let arr = try? PropertyListSerialization.propertyList(from: ioData, format: nil) as? [[String: Any]],
              let io = arr.first,
              (io["BatteryInstalled"] as? Bool ?? true) else {
            return BatteryDiagnosis(
                presence: .notInstalled, condition: .normal, conditionRaw: "N/A",
                stateOfCharge: 100, systemMaxCapacityPercent: 100, designCapacityMah: 0,
                rawMaxCapacityMah: 0, nominalCapacityMah: 0, currentCapacityMah: 0,
                cycleCount: 0, designCycleLimit: 1000, voltageMV: 0, amperageMA: 0,
                powerSource: .connectedAC, adapterWatts: nil, adapterDescription: "AC電源",
                systemLoadMW: nil, deviceName: "デスクトップ Mac", serialNumber: "—", firmwareVersion: "—"
            )
        }

        let prof = parseProfiler(prRes.output)
        let bd = io["BatteryData"] as? [String: Any] ?? [:]
        let ad = io["AdapterDetails"] as? [String: Any] ?? [:]
        let tl = io["PowerTelemetryData"] as? [String: Any] ?? [:]

        let design = num(bd["DesignCapacity"] ?? io["DesignCapacity"]) ?? 4382
        let rawMax = num(bd["AppleRawMaxCapacity"] ?? io["AppleRawMaxCapacity"]) ?? design
        let nominal = num(bd["NominalChargeCapacity"] ?? io["NominalChargeCapacity"]) ?? rawMax
        let currMah = num(bd["AppleRawCurrentCapacity"] ?? bd["RemainingCapacity"]) ?? rawMax

        let soc = num(io["CurrentCapacity"]) ?? prof.soc ?? 100
        let cycles = num(io["CycleCount"]) ?? prof.cycles ?? 0
        let limit = num(io["DesignCycleCount9C"]) ?? 1000
        let calcPct = design > 0 ? Int(round(Double(rawMax) / Double(design) * 100.0)) : 100
        let sysMax = prof.maxPct ?? calcPct

        let lowerCond = prof.cond.lowercased()
        let cond: BatteryCondition = (lowerCond.contains("service") || lowerCond.contains("replace") || lowerCond.contains("poor"))
            ? .serviceRecommended
            : (sysMax < 80 ? .warning : .normal)

        let charging = (io["IsCharging"] as? Bool) ?? false
        let full = (io["FullyCharged"] as? Bool) ?? (soc >= 100)
        let ext = (io["ExternalConnected"] as? Bool) ?? false
        let src: PowerSourceState = charging ? .charging : (ext && full ? .fullOnAC : (ext ? .connectedAC : .onBattery))

        return BatteryDiagnosis(
            presence: .installed,
            condition: cond,
            conditionRaw: prof.cond,
            stateOfCharge: soc,
            systemMaxCapacityPercent: sysMax,
            designCapacityMah: design,
            rawMaxCapacityMah: rawMax,
            nominalCapacityMah: nominal,
            currentCapacityMah: currMah,
            cycleCount: cycles,
            designCycleLimit: limit,
            voltageMV: num(io["Voltage"] ?? io["AppleRawBatteryVoltage"]) ?? 0,
            amperageMA: num(io["InstantAmperage"] ?? io["Amperage"]) ?? 0,
            powerSource: src,
            adapterWatts: num(ad["Watts"]) ?? prof.watts,
            adapterDescription: (ad["Description"] as? String) ?? "電源アダプタ",
            systemLoadMW: num(tl["SystemLoad"]),
            deviceName: (io["DeviceName"] as? String) ?? prof.device,
            serialNumber: (io["Serial"] as? String) ?? prof.serial,
            firmwareVersion: prof.fw
        )
    }

    private struct ProfMeta {
        var soc: Int?
        var cycles: Int?
        var maxPct: Int?
        var cond = "Normal"
        var device = "AppleSmartBattery"
        var serial = "—"
        var fw = "—"
        var watts: Int?
    }

    private static func parseProfiler(_ json: String) -> ProfMeta {
        var m = ProfMeta()
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPPowerDataType"] as? [[String: Any]] else { return m }

        for item in items {
            if let ch = item["sppower_battery_charge_info"] as? [String: Any] {
                m.soc = num(ch["sppower_battery_state_of_charge"])
            }
            if let hl = item["sppower_battery_health_info"] as? [String: Any] {
                m.cycles = num(hl["sppower_battery_cycle_count"])
                m.cond = (hl["sppower_battery_health"] as? String) ?? "Normal"
                if let s = hl["sppower_battery_health_maximum_capacity"] as? String {
                    m.maxPct = Int(s.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces))
                }
            }
            if let md = item["sppower_battery_model_info"] as? [String: Any] {
                m.device = (md["sppower_battery_device_name"] as? String) ?? m.device
                m.serial = (md["sppower_battery_serial_number"] as? String) ?? m.serial
                m.fw = (md["sppower_battery_firmware_version"] as? String) ?? m.fw
            }
            if let w = item["sppower_ac_charger_watts"] as? String { m.watts = Int(w) }
        }
        return m
    }

    private static func num(_ any: Any?) -> Int? { (any as? NSNumber)?.intValue }
}

struct BatteryHealthView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager

    @State private var diag: BatteryDiagnosis?
    @State private var isLoading = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    SectionHeader(
                        title: "内蔵バッテリー健康度診断",
                        subtitle: "最大容量・設計容量比較・充放電サイクル寿命・給電ワット数を詳細チェック",
                        icon: "battery.100percent.bolt",
                        color: .green
                    )
                    Spacer()
                    Button { saveReport() } label: { Label("レポート保存", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.bordered)
                        .disabled(diag == nil || isLoading)
                    Button { Task { await reload() } } label: { Label("再チェック", systemImage: "arrow.clockwise") }
                        .buttonStyle(.borderedProminent)
                        .tint(themeManager.currentTheme.accentColor)
                        .disabled(isLoading)
                }

                if isLoading {
                    HStack { Spacer(); ProgressView("バッテリー健康度と電力テレメトリを解析中…"); Spacer() }.padding(40)
                } else if let d = diag {
                    if d.presence == .notInstalled {
                        HStack(spacing: 14) {
                            Image(systemName: "desktopcomputer").font(.system(size: 38)).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("内蔵バッテリー非搭載のデスクトップ Mac です").font(.headline)
                                Text("AC 電源で直接駆動しているためバッテリー劣化の心配はありません。").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(22)
                        .liquidGlassCard(cornerRadius: 16)
                    } else {
                        overviewCard(d)
                        metricsGrid(d)
                        barsCard(d)
                    }
                }
            }
            .padding()
        }
        .task { await reload() }
    }

    private func overviewCard(_ d: BatteryDiagnosis) -> some View {
        HStack(spacing: 22) {
            gauge(d.systemMaxCapacityPercent, "最大容量", d.condition.color)
            gauge(d.stateOfCharge, "現在の充電", .teal)

            VStack(alignment: .leading, spacing: 6) {
                Label(d.condition.label, systemImage: d.condition.icon)
                    .font(.subheadline.bold())
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(d.condition.color.opacity(0.18)))
                    .foregroundStyle(d.condition.color)

                Text("\(d.powerSource.label)  \(d.adapterWatts.map { "· \($0)W (\(d.adapterDescription))" } ?? "")")
                    .font(.caption.bold())

                Text("コントローラ: \(d.deviceName)  ·  S/N: \(d.serialNumber)  ·  FW: \(d.firmwareVersion)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(18)
        .liquidGlassCard(cornerRadius: 16)
    }

    private func gauge(_ pct: Int, _ label: String, _ color: Color) -> some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.15), lineWidth: 9)
            Circle().trim(from: 0, to: CGFloat(max(0, min(100, pct))) / 100.0)
                .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(pct)%").font(.system(size: 19, weight: .black, design: .rounded))
                Text(label).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 80, height: 80)
    }

    private func metricsGrid(_ d: BatteryDiagnosis) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            tile("健康度 (最大容量)", "\(d.systemMaxCapacityPercent)%", "実測 \(d.rawMaxCapacityMah) / 設計 \(d.designCapacityMah) mAh", d.condition.color)
            tile("充放電サイクル", "\(d.cycleCount) 回", "上限目安 \(d.designCycleLimit) 回（残り \(d.remainingCycles) 回）", .blue)
            tile("電圧 / 充放電電流", String(format: "%.2f V", d.voltageVolts), "電流 \(d.amperageMA) mA", .orange)
            tile("システム消費電力", d.systemLoadMW.map { String(format: "%.1f W", Double($0) / 1000.0) } ?? "—", d.adapterWatts.map { "アダプタ定格 \($0) W" } ?? "バッテリー駆動", .purple)
        }
    }

    private func tile(_ title: String, _ val: String, _ sub: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.bold()).foregroundStyle(color)
            Text(val).font(.system(size: 19, weight: .bold, design: .rounded))
            Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 12)
    }

    private func barsCard(_ d: BatteryDiagnosis) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("設計容量との比較 ＆ サイクル寿命進行度", systemImage: "chart.bar.xaxis")
                .font(.headline).foregroundStyle(.green)
            Divider()
            bar("工場出荷時の設計容量 (Design Capacity)", "\(d.designCapacityMah) mAh (100%)", 1.0, .secondary)
            bar("公称フル充電容量 (Nominal Capacity)", String(format: "%d mAh (%.1f%%)", d.nominalCapacityMah, d.nominalHealthPercent), d.nominalHealthPercent / 100.0, .teal)
            bar("現在の実測最大容量 (AppleRawMaxCapacity)", String(format: "%d mAh (%.1f%% / システム表示 %d%%)", d.rawMaxCapacityMah, d.rawHealthPercent, d.systemMaxCapacityPercent), d.rawHealthPercent / 100.0, d.condition.color)
            bar("充放電サイクル消費率", String(format: "%d / %d 回 (%.1f%%)", d.cycleCount, d.designCycleLimit, d.cycleProgress * 100.0), d.cycleProgress, .blue)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func bar(_ title: String, _ right: String, _ ratio: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(right).font(.system(.caption, design: .monospaced).bold())
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.15))
                    RoundedRectangle(cornerRadius: 5).fill(color).frame(width: geo.size.width * max(0, min(1, ratio)))
                }
            }
            .frame(height: 8)
        }
    }

    private func reload() async {
        isLoading = true
        diag = await BatteryScanner.scan()
        isLoading = false
    }

    private func saveReport() {
        guard let d = diag else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "MacMedic-Battery-Report.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let txt = """
        === MacMedic バッテリー健康度レポート ===
        判定: \(d.condition.label) (\(d.conditionRaw))
        最大容量: \(d.systemMaxCapacityPercent)% / 現在の充電: \(d.stateOfCharge)%
        設計容量: \(d.designCapacityMah) mAh / 実測最大容量: \(d.rawMaxCapacityMah) mAh
        充放電回数: \(d.cycleCount) / \(d.designCycleLimit) 回
        電圧: \(String(format: "%.3f V", d.voltageVolts)) / 電流: \(d.amperageMA) mA
        """
        try? txt.write(to: url, atomically: true, encoding: .utf8)
        appState.notify("バッテリー診断レポートを保存しました ✨")
    }
}
