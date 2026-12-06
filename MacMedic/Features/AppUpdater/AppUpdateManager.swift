import Foundation
import Combine

enum CheckSchedule: String, CaseIterable, Identifiable {
    case manual = "手動のみ"
    case launch = "起動時に毎回"
    case daily  = "1日1回"
    case weekly = "1週間に1回"

    var id: String { rawValue }

    var interval: TimeInterval? {
        switch self {
        case .manual, .launch: return nil
        case .daily:           return 60 * 60 * 24
        case .weekly:          return 60 * 60 * 24 * 7
        }
    }
}

enum InstallPolicy: String, CaseIterable, Identifiable {
    case notifyOnly  = "お知らせのみ"
    case autoInstall = "自動インストール"

    var id: String { rawValue }
}

enum UpdateTrigger {
    case manual
    case automatic
}

enum UpdateState: Equatable {
    case idle
    case working(String)
    case done
    case failed(String)
}

@MainActor
final class AppUpdateManager: ObservableObject {
    static let shared = AppUpdateManager()

    @Published private(set) var trackedApps: [UpdatableApp] = []
    @Published private(set) var updates: [AvailableUpdate] = []
    @Published private(set) var unsupportedApps: [String] = []
    @Published private(set) var states: [String: UpdateState] = [:]
    @Published private(set) var isChecking = false
    @Published private(set) var isInstallingAll = false
    @Published private(set) var statusText = "未チェック"
    @Published private(set) var log: [String] = []
    @Published private(set) var lastCheck: Date?
    @Published private(set) var skippedVersions: [String: String] = [:]

    @Published var schedule: CheckSchedule {
        didSet { defaults.set(schedule.rawValue, forKey: Keys.schedule) }
    }
    @Published var installPolicy: InstallPolicy {
        didSet { defaults.set(installPolicy.rawValue, forKey: Keys.policy) }
    }

    private let defaults = UserDefaults.standard
    private var schedulerTask: Task<Void, Never>?
    private var checkedThisLaunch = false

    private enum Keys {
        static let schedule  = "macmedic.update.schedule"
        static let policy    = "macmedic.update.policy"
        static let lastCheck = "macmedic.update.lastCheck"
        static let skipped   = "macmedic.update.skipped"
    }

    private init() {
        schedule = CheckSchedule(rawValue: defaults.string(forKey: Keys.schedule) ?? "") ?? .daily
        installPolicy = InstallPolicy(rawValue: defaults.string(forKey: Keys.policy) ?? "") ?? .notifyOnly
        lastCheck = defaults.object(forKey: Keys.lastCheck) as? Date
        skippedVersions = defaults.dictionary(forKey: Keys.skipped) as? [String: String] ?? [:]
    }

    func startScheduler() {
        guard schedulerTask == nil else { return }
        schedulerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            while !Task.isCancelled {
                await self?.checkIfDue()
                try? await Task.sleep(nanoseconds: 3_600_000_000_000)
            }
        }
    }

    private func checkIfDue() async {
        guard !isChecking, !isInstallingAll else { return }
        switch schedule {
        case .manual: return
        case .launch: guard !checkedThisLaunch else { return }
        case .daily, .weekly:
            if let last = lastCheck, let iv = schedule.interval, Date().timeIntervalSince(last) < iv {
                return
            }
        }
        await check(trigger: .automatic)
    }

    func check(trigger: UpdateTrigger) async {
        guard !isChecking else { return }
        isChecking = true
        checkedThisLaunch = true
        defer { isChecking = false }

        statusText = "インストール済みアプリを走査しています…"
        let casks = await HomebrewBridge.installedCasks()
        let disc = await Task.detached(priority: .userInitiated) {
            AppDiscovery.scan(casks: casks)
        }.value

        trackedApps = disc.apps
        unsupportedApps = disc.unsupported

        statusText = "\(disc.apps.count) 個のアプリの更新情報を確認中…"
        var found = await fetchUpdates(for: disc.apps)
        found.sort { $0.app.name.localizedCaseInsensitiveCompare($1.app.name) == .orderedAscending }

        updates = found.filter { skippedVersions[$0.app.bundleID] != $0.newVersion }
        states = states.filter { k, _ in updates.contains { $0.id == k } }

        lastCheck = Date()
        defaults.set(lastCheck, forKey: Keys.lastCheck)
        statusText = updates.isEmpty ? "すべての対象アプリが最新です ✨" : "\(updates.count) 個のアップデートが利用可能です"
        appendLog("🔍 更新チェック完了: 対象 \(disc.apps.count) 個 / 更新あり \(updates.count) 個")

        if trigger == .automatic && !updates.isEmpty {
            if installPolicy == .autoInstall {
                await installAll(trigger: .automatic)
            } else {
                AppState.shared.notify("\(updates.count) 個のアプリにアップデートがあります 🔄")
            }
        }
    }

    private func fetchUpdates(for apps: [UpdatableApp]) async -> [AvailableUpdate] {
        var results: [AvailableUpdate] = []
        await withTaskGroup(of: AvailableUpdate?.self) { group in
            var iter = apps.filter { $0.source != .homebrew }.makeIterator()
            for _ in 0..<6 {
                guard let app = iter.next() else { break }
                group.addTask { await UpdateChecker.check(app) }
            }
            for await res in group {
                if let res { results.append(res) }
                if let next = iter.next() {
                    group.addTask { await UpdateChecker.check(next) }
                }
            }
        }

        let brewApps = apps.filter { $0.source == .homebrew }
        if !brewApps.isEmpty {
            let outdated = await HomebrewBridge.outdated()
            for app in brewApps {
                if let ver = outdated[app.feed] {
                    results.append(AvailableUpdate(app: app, newVersion: ver, downloadURL: "", edSignature: nil, sha512: nil, releaseNotesURL: nil, sizeBytes: 0))
                }
            }
        }
        return results
    }

    func installAll(trigger: UpdateTrigger) async {
        guard !isInstallingAll else { return }
        isInstallingAll = true
        defer { isInstallingAll = false }

        for item in updates {
            await install(item, trigger: trigger)
        }

        AppState.shared.notify(updates.isEmpty ? "すべてのアプリを最新に更新しました ✨" : "一部のアプリの更新が完了しました")
    }

    func install(_ update: AvailableUpdate, trigger: UpdateTrigger) async {
        if case .working = states[update.id] { return }

        let policy: RunningAppPolicy = (trigger == .automatic) ? .skipIfRunning : .quitAndRelaunch
        let installer = UpdateInstaller(update: update, policy: policy) { [weak self] msg in
            self?.states[update.id] = .working(msg)
        }

        states[update.id] = .working("準備中…")
        appendLog("⬇️ \(update.app.name) \(update.app.shortVersion) → \(update.newVersion)")

        do {
            let outcome = try await installer.run()
            switch outcome {
            case .skippedRunning:
                states[update.id] = .idle
                appendLog("  ⏸ \(update.app.name) は起動中のためスキップしました")
            case .installed:
                states[update.id] = .done
                updates.removeAll { $0.id == update.id }
                appendLog("  ✅ \(update.app.name) を \(update.newVersion) に更新しました")
            }
        } catch {
            states[update.id] = .failed(error.localizedDescription)
            appendLog("  ❌ \(update.app.name): \(error.localizedDescription)")
        }
    }

    func skip(_ update: AvailableUpdate) {
        skippedVersions[update.app.bundleID] = update.newVersion
        defaults.set(skippedVersions, forKey: Keys.skipped)
        updates.removeAll { $0.id == update.id }
    }

    func clearSkipped() {
        skippedVersions = [:]
        defaults.removeObject(forKey: Keys.skipped)
    }

    private func appendLog(_ line: String) {
        log.append(line)
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }
}
