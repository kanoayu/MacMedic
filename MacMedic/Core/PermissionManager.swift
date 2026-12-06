import SwiftUI
import AppKit
import Combine

@MainActor
final class PermissionManager: ObservableObject {
    static let shared = PermissionManager()

    private let seenGuideKey = "macmedic.hasSeenFDAGuide.v3"

    @Published private(set) var hasFullDiskAccess: Bool = false

    var hasSeenGuide: Bool {
        get { UserDefaults.standard.bool(forKey: seenGuideKey) }
        set { UserDefaults.standard.set(newValue, forKey: seenGuideKey) }
    }

    private init() {
        checkPermissions()
    }

    func checkPermissions() {
        let home = NSHomeDirectory()
        let probes = [
            "\(home)/Library/Safari",
            "\(home)/Library/Mail",
            "\(home)/Library/Messages",
            "/Library/Application Support/com.apple.TCC",
        ]

        let fm = FileManager.default
        let granted = probes.contains { path in
            (try? fm.contentsOfDirectory(atPath: path)) != nil
        }

        hasFullDiskAccess = granted
    }

    func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}

struct FullDiskAccessGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var permissionManager: PermissionManager
    @EnvironmentObject var themeManager: ThemeManager

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(themeManager.currentTheme.accentColor.opacity(0.16))
                        .frame(width: 54, height: 54)
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(themeManager.currentTheme.accentColor)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("フルディスクアクセス権限のご案内")
                        .font(.title3.bold())
                    Text("すべてのキャッシュ・ブラウザ一時データ・残存ファイルを漏れなくスキャン＆削除するために推奨されます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                stepRow(number: "1", title: "「システム設定を開く」をクリック", detail: "プライバシーとセキュリティ ＞ フルディスクアクセス画面が開きます。")
                stepRow(number: "2", title: "リストから「MacMedic」をオンにする", detail: "リストにない場合は下部の「＋」ボタンから MacMedic を追加してください。")
                stepRow(number: "3", title: "「権限を再確認」をクリック", detail: "緑色の「付与済み」になれば準備完了です！")
            }

            HStack(spacing: 8) {
                Image(systemName: permissionManager.hasFullDiskAccess ? "checkmark.seal.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(permissionManager.hasFullDiskAccess ? .green : .orange)
                Text(permissionManager.hasFullDiskAccess ? "現在の状態：フルディスクアクセス付与済み ✨" : "現在の状態：未設定（一部の保護キャッシュがスキップされます）")
                    .font(.caption.bold())
                Spacer()
                Button("権限を再確認") {
                    permissionManager.checkPermissions()
                }
                .controlSize(.small)
            }
            .padding(10)
            .liquidGlassCard(cornerRadius: 10)

            HStack {
                Button("あとで設定する") {
                    permissionManager.hasSeenGuide = true
                    dismiss()
                }
                .buttonStyle(.bordered)

                Spacer()

                Button {
                    permissionManager.hasSeenGuide = true
                    permissionManager.openSystemSettings()
                } label: {
                    Label("システム設定を開く", systemImage: "gearshape.fill")
                        .bold()
                }
                .buttonStyle(.borderedProminent)
                .tint(themeManager.currentTheme.accentColor)
            }
        }
        .padding(24)
        .frame(width: 500)
    }

    private func stepRow(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.system(size: 13, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(themeManager.currentTheme.accentColor))

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
