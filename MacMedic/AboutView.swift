import SwiftUI
import AppKit

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var themeManager: ThemeManager

    private var versionString: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "3.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(ver) (Build \(build))"
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                themeManager.currentTheme.backgroundGradient

                VStack(spacing: 10) {
                    if let img = NSImage(named: "AppIcon") {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 92, height: 92)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .shadow(color: themeManager.currentTheme.accentColor.opacity(0.32), radius: 10, x: 0, y: 4)
                    }

                    Text("MacMedic")
                        .font(.system(size: 26, weight: .black, design: .rounded))
                    Text(AppState.versionName)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(themeManager.currentTheme.accentColor)
                }
                .padding(.vertical, 24)
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 14) {
                VStack(spacing: 6) {
                    infoRow("バージョン", versionString)
                    infoRow("対応 macOS", "macOS 13.0 Ventura 〜 macOS 27 Golden Gate")
                    infoRow("バイナリ構成", "Universal Binary (arm64 + x86_64)")
                    infoRow("デザイン", "Liquid Glass Multi-Theme UI")
                    infoRow("ライセンス", "MIT License")
                }
                .padding(12)
                .liquidGlassCard(cornerRadius: 12)

                Text("Copyright © 2026 kanoayu. All rights reserved.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Button("閉じる") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(themeManager.currentTheme.accentColor)
            }
            .padding(20)
        }
        .frame(width: 390)
        .fixedSize()
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption.bold())
                .foregroundStyle(.secondary)
                .frame(width: 95, alignment: .leading)
            Text(value)
                .font(.caption)
            Spacer()
        }
    }
}
