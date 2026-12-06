import SwiftUI

struct ContentView: View {
    @EnvironmentObject var authManager: AuthorizationManager
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager
    @EnvironmentObject var permissionManager: PermissionManager

    var body: some View {
        ZStack(alignment: .top) {
            themeManager.currentTheme.backgroundGradient
                .ignoresSafeArea()

            NavigationSplitView {
                SidebarView()
            } detail: {
                detailView(for: appState.selectedSection)
                    .id(appState.selectedSection)
                    .background(Color.clear)
            }
            .task {
                permissionManager.checkPermissions()
                AppUpdateManager.shared.startScheduler()

                if !permissionManager.hasFullDiskAccess && !permissionManager.hasSeenGuide {
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    appState.showFullDiskAccessSheet = true
                }
            }

            if let toast = appState.toast {
                ToastBannerView(banner: toast)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(99)
                    .padding(.top, 10)
            }
        }
        .animation(.spring(duration: 0.28), value: appState.toast)
        .sheet(isPresented: $appState.showFullDiskAccessSheet) {
            FullDiskAccessGuideSheet()
                .environmentObject(permissionManager)
                .environmentObject(themeManager)
        }
    }

    @ViewBuilder
    private func detailView(for section: SidebarSection) -> some View {
        switch section {
        case .dashboard:     DashboardView()
        case .cache:         CacheView()
        case .leftovers:     LeftoversView()
        case .uninstaller:   UninstallerView()
        case .intelApps:     IntelAppsView()
        case .appUpdate:     AppUpdateView()
        case .smartCheck:    SmartDiagnosticsView()
        case .batteryHealth: BatteryHealthView()
        case .storage:       StorageView()
        case .installer:     InstallerView()
        case .backup:        BackupView()
        case .startup:       StartupItemsView()
        case .network:       NetworkView()
        case .sysinfo:       SysInfoView()
        }
    }
}

// MARK: - Grouped Modern Sidebar

struct SidebarView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager
    @ObservedObject private var updater = AppUpdateManager.shared

    var body: some View {
        List(selection: $appState.selectedSection) {
            ForEach(SidebarGroup.allCases) { group in
                Section(group.rawValue) {
                    ForEach(SidebarSection.sections(in: group)) { section in
                        sidebarRow(section)
                            .tag(section)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("MacMedic 3")
        .navigationSplitViewColumnWidth(min: 225, ideal: 242)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                Divider()
                HStack(spacing: 8) {
                    if let icon = NSImage(named: "AppIcon") {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 26, height: 26)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("MacMedic \(AppState.versionName)")
                            .font(.system(size: 11, weight: .bold))
                        Text(AppState.versionSubtitle)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            }
            .padding(.bottom, 4)
        }
    }

    private func sidebarRow(_ section: SidebarSection) -> some View {
        HStack(spacing: 9) {
            Image(systemName: section.icon)
                .foregroundStyle(section.color)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 20)

            Text(section.rawValue)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)

            Spacer()

            if section == .appUpdate && updater.updates.count > 0 {
                Text("\(updater.updates.count)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.teal))
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture {
            appState.selectedSection = section
        }
    }
}

// MARK: - Toast Banner

struct ToastBannerView: View {
    let banner: ToastBanner
    @EnvironmentObject var themeManager: ThemeManager

    private var tint: Color {
        switch banner.kind {
        case .success: return themeManager.currentTheme.accentColor
        case .warning: return .orange
        case .error:   return .red
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: banner.kind.icon)
                .foregroundStyle(tint)
            Text(banner.message)
                .font(.system(size: 13, weight: .semibold))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .liquidGlassCard(cornerRadius: 12)
        .shadow(radius: 6)
    }
}

// MARK: - Shared Section Header

struct SectionHeader: View {
    let title: String
    let subtitle: String
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(color.opacity(0.16))
                    .frame(width: 46, height: 46)
                Image(systemName: icon)
                    .font(.system(size: 23))
                    .foregroundStyle(color)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.bold())
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
