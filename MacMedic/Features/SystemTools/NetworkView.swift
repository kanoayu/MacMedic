import SwiftUI

struct NetworkView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var authManager: AuthorizationManager
    @EnvironmentObject var themeManager: ThemeManager

    @State private var localIP = "—"
    @State private var gatewayIP = "—"
    @State private var dnsServers = "—"
    @State private var pingResult = ""
    @State private var isPinging = false
    @State private var isFlushing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    SectionHeader(
                        title: "ネットワーク診断 ＆ DNSリフレッシュ",
                        subtitle: "IPアドレス・ゲートウェイ・DNS設定の確認と応答速度テスト・DNSキャッシュ消去",
                        icon: "wifi.circle.fill",
                        color: .cyan
                    )
                    Spacer()
                    Button { Task { await loadNetworkInfo() } } label: {
                        Label("再取得", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    infoTile("ローカル IPv4", localIP, "network", .cyan)
                    infoTile("デフォルトゲートウェイ", gatewayIP, "arrow.triangle.branch", .blue)
                    infoTile("DNS サーバー", dnsServers, "server.rack", .teal)
                }

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("DNS キャッシュフラッシュ").font(.subheadline.bold())
                        Text("Webサイトの表示不具合や名前解決の遅延時に macOS の DNS キャッシュをリセットします（Touch ID 対応）。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await flushDNS() }
                    } label: {
                        Label(isFlushing ? "実行中…" : "DNSキャッシュを消去", systemImage: "arrow.clockwise.icloud.fill")
                            .bold()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.cyan)
                    .disabled(isFlushing)
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 14)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("インターネット疎通・応答速度テスト (Ping)", systemImage: "waveform.path")
                            .font(.headline)
                        Spacer()
                        Button {
                            Task { await runPing() }
                        } label: {
                            Label(isPinging ? "計測中…" : "接続テスト実行 (1.1.1.1 / 8.8.8.8)", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(themeManager.currentTheme.accentColor)
                        .disabled(isPinging)
                    }
                    if !pingResult.isEmpty {
                        Divider()
                        Text(pingResult)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 14)
            }
            .padding()
        }
        .task { await loadNetworkInfo() }
    }

    private func infoTile(_ title: String, _ val: String, _ icon: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.caption.bold()).foregroundStyle(color)
            Text(val).font(.system(size: 16, weight: .bold, design: .monospaced)).lineLimit(2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 12)
    }

    private func loadNetworkInfo() async {
        async let ip = Shell.runAsync("ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null")
        async let gw = Shell.runAsync("route -n get default 2>/dev/null | awk '/gateway:/{print $2}'")
        async let dns = Shell.runAsync("scutil --dns 2>/dev/null | awk '/nameserver\\[[0-9]+\\]/{print $3}' | head -2")

        let (i, g, d) = await (ip, gw, dns)
        localIP = i.output.isEmpty ? "未接続" : i.output
        gatewayIP = g.output.isEmpty ? "—" : g.output
        dnsServers = d.output.isEmpty ? "自動" : d.output.replacingOccurrences(of: "\n", with: ", ")
    }

    private func runPing() async {
        isPinging = true
        let r1 = await Shell.runAsync("/sbin/ping -c 3 -t 5 1.1.1.1 2>&1 | tail -2")
        let r2 = await Shell.runAsync("/sbin/ping -c 3 -t 5 8.8.8.8 2>&1 | tail -2")
        pingResult = "=== Cloudflare (1.1.1.1) ===\n\(r1.output)\n\n=== Google DNS (8.8.8.8) ===\n\(r2.output)"
        isPinging = false
    }

    private func flushDNS() async {
        isFlushing = true
        defer { isFlushing = false }

        if await CleanerHelper.shared.refreshStatus() == .installed {
            if (try? await CleanerHelper.shared.run(.flushDNS, reason: "DNSキャッシュをリセットします")) != nil {
                appState.notify("DNSキャッシュをリセットしました ✨")
                return
            }
        }

        do {
            _ = try await authManager.runPrivilegedShell("/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder 2>/dev/null || true")
            appState.notify("DNSキャッシュをリセットしました ✨")
        } catch AuthError.userCancelled {
            return
        } catch {
            appState.notify("エラー: \(error.localizedDescription)", kind: .error)
        }
    }
}
