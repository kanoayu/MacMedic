import SwiftUI
import Combine

enum ToastKind {
    case success
    case warning
    case error

    var icon: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error:   return "xmark.octagon.fill"
        }
    }
}

struct ToastBanner: Equatable {
    let message: String
    let kind: ToastKind
}

enum SidebarGroup: String, CaseIterable, Identifiable {
    case overview    = "ホーム"
    case cleanup     = "クリーン＆アプリ整理"
    case diagnostics = "ハードウェア健康診断"
    case systemTools = "OS＆システムツール"

    var id: String { rawValue }
}

enum SidebarSection: String, CaseIterable, Identifiable {
    case dashboard     = "ダッシュボード"
    case cache         = "キャッシュ・一時ファイル"
    case leftovers     = "残存ファイル削除"
    case uninstaller   = "アンインストーラー"
    case intelApps     = "Intelアプリ検出"
    case appUpdate     = "アプリアップデート"
    case smartCheck    = "S.M.A.R.T.診断"
    case batteryHealth = "バッテリー健康度"
    case storage       = "ストレージ分析"
    case installer     = "macOSインストーラー"
    case backup        = "バックアップ管理"
    case startup       = "起動項目管理"
    case network       = "ネットワーク診断"
    case sysinfo       = "システム情報"

    var id: String { rawValue }

    var group: SidebarGroup {
        switch self {
        case .dashboard:
            return .overview
        case .cache, .leftovers, .uninstaller, .intelApps, .appUpdate:
            return .cleanup
        case .smartCheck, .batteryHealth, .storage:
            return .diagnostics
        case .installer, .backup, .startup, .network, .sysinfo:
            return .systemTools
        }
    }

    var icon: String {
        switch self {
        case .dashboard:     return "sparkles.rectangle.stack.fill"
        case .cache:         return "bolt.horizontal.circle.fill"
        case .leftovers:     return "folder.badge.minus"
        case .uninstaller:   return "trash.circle.fill"
        case .intelApps:     return "cpu.fill"
        case .appUpdate:     return "arrow.triangle.2.circlepath.circle.fill"
        case .smartCheck:    return "waveform.path.ecg.rectangle.fill"
        case .batteryHealth: return "battery.100percent.bolt"
        case .storage:       return "chart.pie.fill"
        case .installer:     return "arrow.down.circle.fill"
        case .backup:        return "externaldrive.fill.badge.timemachine"
        case .startup:       return "power.circle.fill"
        case .network:       return "wifi.circle.fill"
        case .sysinfo:       return "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .dashboard:     return .pink
        case .cache:         return .orange
        case .leftovers:     return .purple
        case .uninstaller:   return .red
        case .intelApps:     return .indigo
        case .appUpdate:     return .teal
        case .smartCheck:    return .cyan
        case .batteryHealth: return .green
        case .storage:       return .mint
        case .installer:     return .blue
        case .backup:        return .purple
        case .startup:       return .yellow
        case .network:       return .cyan
        case .sysinfo:       return .gray
        }
    }

    static func sections(in group: SidebarGroup) -> [SidebarSection] {
        allCases.filter { $0.group == group }
    }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    static let versionNumber = "3.0"
    static let versionName = "3.0 \u{201C}Liquid Pulse\u{201D}"
    static let versionSubtitle = "Mac総合メンテナンス＆ヘルスケアスイート"

    @Published var selectedSection: SidebarSection = .dashboard
    @Published var toast: ToastBanner? = nil
    @Published var showFullDiskAccessSheet: Bool = false

    private var dismissTask: Task<Void, Never>?

    private init() {}

    func notify(_ message: String, kind: ToastKind = .success) {
        dismissTask?.cancel()
        toast = ToastBanner(message: message, kind: kind)

        dismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self.toast = nil
        }
    }
}
