import SwiftUI

@main
struct MacMedicApp: App {
    @StateObject private var authManager = AuthorizationManager.shared
    @StateObject private var appState = AppState.shared
    @StateObject private var themeManager = ThemeManager.shared
    @StateObject private var permissionManager = PermissionManager.shared
    @State private var showAbout = false

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(authManager)
                .environmentObject(appState)
                .environmentObject(themeManager)
                .environmentObject(permissionManager)
                .frame(minWidth: 1000, minHeight: 660)
                .sheet(isPresented: $showAbout) {
                    AboutView()
                        .environmentObject(themeManager)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button("MacMedic について") {
                    showAbout = true
                }
            }
        }
    }
}
