import Foundation
import Combine

enum CleanerHelperStatus {
    case installed
    case outdated
    case missing
}

enum PrivilegeMode {
    case touchID
    case password
}

enum CleanerError: LocalizedError {
    case cancelled
    case authFailed(String)
    case notInstalled
    case execFailed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:           return "Touch ID 認証がキャンセルされました。"
        case .authFailed(let msg): return "Touch ID 認証エラー: \(msg)"
        case .notInstalled:        return "Touch ID 特権ヘルパーが未セットアップです。"
        case .execFailed(let msg): return "特権ヘルパー実行エラー: \(msg)"
        }
    }
}

enum CleanerAction {
    case clean([String])
    case removeLeftovers([String])
    case trashLeftovers(userHome: String, uid: UInt32, paths: [String])
    case purge
    case flushDNS

    var arguments: [String] {
        switch self {
        case .clean(let paths):
            return ["clean"] + paths
        case .removeLeftovers(let paths):
            return ["remove-leftovers"] + paths
        case .trashLeftovers(let userHome, let uid, let paths):
            return ["trash-leftovers", userHome, String(uid)] + paths
        case .purge:
            return ["purge"]
        case .flushDNS:
            return ["flush-dns"]
        }
    }
}

@MainActor
final class CleanerHelper: ObservableObject {
    static let shared = CleanerHelper()

    nonisolated static let helperVersion = "3.0.0"
    nonisolated static let helperPath    = "/Library/PrivilegedHelperTools/com.kanoayu.MacMedic.cleaner"
    nonisolated static let sudoersPath   = "/private/etc/sudoers.d/macmedic_cleaner"

    static let allowedCleanDirs: [String] = [
        "/private/tmp",
        "/private/var/tmp",
        "/Library/Caches",
        "/Library/Logs",
        "/Library/Logs/DiagnosticReports",
        "/opt/homebrew/var/cache",
        "/usr/local/var/cache",
    ]

    @Published private(set) var status: CleanerHelperStatus = .missing

    private init() {}

    @discardableResult
    func refreshStatus() async -> CleanerHelperStatus {
        let detected = await detectStatus()
        status = detected
        return detected
    }

    private func detectStatus() async -> CleanerHelperStatus {
        guard FileManager.default.fileExists(atPath: Self.helperPath) else {
            return .missing
        }

        let res = await runSudo(["version"])
        guard res.exitCode == 0 else {
            return .missing
        }

        let ver = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return ver == Self.helperVersion ? .installed : .outdated
    }

    func install() async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("MacMedicHelper-\(UUID().uuidString)")
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let scriptURL = workDir.appendingPathComponent("cleaner")
        let sudoersURL = workDir.appendingPathComponent("sudoers")
        try Self.makeScript().write(to: scriptURL, atomically: true, encoding: .utf8)
        try Self.makeSudoers().write(to: sudoersURL, atomically: true, encoding: .utf8)

        let cmd = [
            "/bin/mkdir -p /Library/PrivilegedHelperTools /private/etc/sudoers.d",
            "/usr/sbin/visudo -cf '\(sudoersURL.path)' >/dev/null",
            "/usr/bin/install -o root -g wheel -m 755 '\(scriptURL.path)' '\(Self.helperPath)'",
            "/usr/bin/install -o root -g wheel -m 440 '\(sudoersURL.path)' '\(Self.sudoersPath)'",
            "{ /usr/sbin/visudo -c >/dev/null || { /bin/rm -f '\(Self.sudoersPath)'; exit 1; }; }",
        ].joined(separator: " && ")

        _ = try await AuthorizationManager.shared.runPrivilegedShell(cmd)
        await refreshStatus()
    }

    func uninstall() async throws {
        let cmd = "/bin/rm -f '\(Self.sudoersPath)' '\(Self.helperPath)'"
        _ = try await AuthorizationManager.shared.runPrivilegedShell(cmd)
        await refreshStatus()
    }

    func run(_ action: CleanerAction, reason: String) async throws -> [String] {
        guard await refreshStatus() == .installed else {
            throw CleanerError.notInstalled
        }

        let auth = await AuthorizationManager.shared.authenticate(reason: reason)
        switch auth {
        case .success:
            break
        case .cancelled:
            throw CleanerError.cancelled
        case .unavailable:
            throw CleanerError.authFailed("生体認証またはログイン認証が利用できません")
        case .failed(let msg):
            throw CleanerError.authFailed(msg)
        }

        let res = await runSudo(action.arguments)
        guard res.exitCode == 0 else {
            throw CleanerError.execFailed(res.output.isEmpty ? "exit \(res.exitCode)" : res.output)
        }

        return res.output.split(separator: "\n").map(String.init)
    }

    private func runSudo(_ args: [String]) async -> (output: String, exitCode: Int32) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let pipe = Pipe()

                process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
                process.arguments = ["-n", Self.helperPath] + args
                process.standardOutput = pipe
                process.standardError = pipe
                process.standardInput = FileHandle.nullDevice

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: (error.localizedDescription, -1))
                    return
                }

                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                let text = String(data: data, encoding: .utf8) ?? ""
                continuation.resume(returning: (text, process.terminationStatus))
            }
        }
    }

    private static func makeSudoers() -> String {
        let user = NSUserName()
        let isSimple = user.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) }
        let spec = isSimple ? user : "\"\(user)\""

        return """
        # MacMedic v3.0: Touch ID 認証後に専用ヘルパーをパスワードなしで実行するルール
        \(spec) ALL=(root) NOPASSWD: \(helperPath)

        """
    }

    private static func makeScript() -> String {
        let allowed = allowedCleanDirs.map { "\"\($0)\"" }.joined(separator: "|")

        return #"""
        #!/bin/sh
        PATH=/usr/bin:/bin:/usr/sbin:/sbin
        export PATH
        umask 022

        HELPER_VERSION="__VERSION__"

        clean_dir() {
            target="$1"
            case "$target" in
                __ALLOWED__) ;;
                *) echo "DENIED $target"; return 0 ;;
            esac

            if [ -L "$target" ]; then
                echo "DENIED $target"
                return 0
            fi

            if [ ! -d "$target" ]; then
                echo "SKIP $target"
                return 0
            fi

            # ロック解除・書き込み権限付与を行った上で、launchd稼働ソケットを保護しつつ徹底削除
            /usr/bin/find "$target" -mindepth 1 -maxdepth 1 \
                ! -name "com.apple.launchd.*" \
                ! -name ".DS_Store" \
                -exec /usr/bin/chflags -R nouchg {} + 2>/dev/null || true

            /usr/bin/find "$target" -mindepth 1 -maxdepth 1 \
                ! -name "com.apple.launchd.*" \
                -exec /bin/chmod -R u+rwX {} + 2>/dev/null || true

            /usr/bin/find "$target" -mindepth 1 -maxdepth 1 \
                ! -name "com.apple.launchd.*" \
                -exec /bin/rm -rf {} + 2>/dev/null || true

            echo "CLEANED $target"
        }

        validate_leftover() {
            target="$1"
            case "$target" in
                */../*|*/..|../*|..) echo "DENIED $target"; return 1 ;;
            esac

            if [ -L "$target" ]; then
                echo "DENIED $target"
                return 1
            fi

            parent="$(/usr/bin/dirname "$target")"
            base="$(/usr/bin/basename "$target")"

            case "$base" in
                ""|"."|".."|"com.apple."*|"group.com.apple."*|"Apple")
                    echo "DENIED $target"
                    return 1
                    ;;
            esac

            case "$parent" in
                "/Library/LaunchAgents"|"/Library/LaunchDaemons"|"/Library/Preferences"|"/Library/Application Support"|"/Library/Caches"|"/Library/Logs")
                    return 0
                    ;;
                "/Users/"*"/Library/LaunchAgents"|"/Users/"*"/Library/Preferences"|"/Users/"*"/Library/Application Support"|"/Users/"*"/Library/Caches"|"/Users/"*"/Library/Containers"|"/Users/"*"/Library/Saved Application State"|"/Users/"*"/Library/HTTPStorages"|"/Users/"*"/Library/WebKit"|"/Users/"*"/Library/Logs")
                    rel="${parent#/Users/}"
                    user_part="${rel%%/Library/*}"
                    case "$user_part" in
                        ""|*/*) echo "DENIED $target"; return 1 ;;
                    esac
                    return 0
                    ;;
                *)
                    echo "DENIED $target"
                    return 1
                    ;;
            esac
        }

        remove_leftover() {
            target="$1"
            validate_leftover "$target" || return 0
            if [ ! -e "$target" ]; then
                echo "SKIP $target"
                return 0
            fi
            /usr/bin/chflags -R nouchg "$target" 2>/dev/null || true
            /bin/chmod -R u+rwX "$target" 2>/dev/null || true
            /bin/rm -rf "$target" 2>/dev/null
            if [ -e "$target" ]; then
                echo "FAILED $target"
            else
                echo "REMOVED $target"
            fi
        }

        trash_leftover() {
            trash_dir="$1"
            uid="$2"
            stamp="$3"
            idx="$4"
            target="$5"
            validate_leftover "$target" || return 0
            if [ ! -e "$target" ]; then
                echo "SKIP $target"
                return 0
            fi
            base="$(/usr/bin/basename "$target")"
            dest="$trash_dir/${stamp}_${idx}_${base}"
            /bin/mv "$target" "$dest" 2>/dev/null && /usr/sbin/chown -R "$uid" "$dest" 2>/dev/null
            if [ -e "$target" ]; then
                echo "FAILED $target"
            else
                echo "REMOVED $target"
            fi
        }

        case "${1:-}" in
            version)
                echo "$HELPER_VERSION"
                ;;
            clean)
                shift
                for p in "$@"; do
                    clean_dir "$p"
                done
                ;;
            remove-leftovers)
                shift
                for p in "$@"; do
                    remove_leftover "$p"
                done
                ;;
            trash-leftovers)
                shift
                user_home="${1:-}"
                uid="${2:-}"
                shift 2 2>/dev/null || exit 64
                case "$user_home" in
                    "/Users/"*)
                        rel="${user_home#/Users/}"
                        case "$rel" in
                            ""|*/*) echo "DENIED_TRASH $user_home"; exit 1 ;;
                        esac
                        ;;
                    *) echo "DENIED_TRASH $user_home"; exit 1 ;;
                esac
                case "$uid" in
                    ""|*[!0-9]*) echo "DENIED_UID $uid"; exit 1 ;;
                esac
                trash_dir="$user_home/.Trash"
                if [ -L "$trash_dir" ] || [ ! -d "$trash_dir" ]; then
                    echo "DENIED_TRASH $trash_dir"
                    exit 1
                fi
                stamp="$(/bin/date +%s)"
                idx=0
                for p in "$@"; do
                    trash_leftover "$trash_dir" "$uid" "$stamp" "$idx" "$p"
                    idx=$((idx + 1))
                done
                ;;
            purge)
                /usr/sbin/purge && echo "PURGED"
                ;;
            flush-dns)
                /usr/bin/dscacheutil -flushcache 2>/dev/null || true
                /usr/bin/killall -HUP mDNSResponder 2>/dev/null || true
                echo "FLUSHED"
                ;;
            *)
                exit 64
                ;;
        esac
        exit 0
        """#
        .replacingOccurrences(of: "__VERSION__", with: helperVersion)
        .replacingOccurrences(of: "__ALLOWED__", with: allowed)
    }
}
