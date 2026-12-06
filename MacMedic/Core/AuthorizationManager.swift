import Foundation
import LocalAuthentication
import Combine

enum AuthError: LocalizedError {
    case userCancelled
    case executionFailed(String)

    var errorDescription: String? {
        switch self {
        case .userCancelled:
            return "認証がキャンセルされました。"
        case .executionFailed(let msg):
            return msg
        }
    }
}

enum BiometricAuthOutcome {
    case success
    case cancelled
    case unavailable
    case failed(String)
}

@MainActor
final class AuthorizationManager: ObservableObject {
    static let shared = AuthorizationManager()

    private init() {}

    var canUseTouchID: Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    func authenticate(reason: String) async -> BiometricAuthOutcome {
        let context = LAContext()
        context.localizedCancelTitle = "キャンセル"

        var authError: NSError?
        let policy: LAPolicy = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authError)
            ? .deviceOwnerAuthenticationWithBiometrics
            : .deviceOwnerAuthentication

        guard context.canEvaluatePolicy(policy, error: &authError) else {
            return .unavailable
        }

        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(policy, localizedReason: reason) { ok, error in
                if ok {
                    continuation.resume(returning: .success)
                    return
                }

                if let laErr = error as? LAError,
                   laErr.code == .userCancel || laErr.code == .appCancel || laErr.code == .systemCancel {
                    continuation.resume(returning: .cancelled)
                    return
                }

                continuation.resume(returning: .failed(error?.localizedDescription ?? "認証エラー"))
            }
        }
    }

    /// 管理者パスワードダイアログ（osascript経由）で特権コマンドを1回実行する
    func runPrivilegedShell(_ command: String) async throws -> String {
        let appleScript = buildAppleScript(for: command)

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let inPipe = Pipe()
                let outPipe = Pipe()
                let errPipe = Pipe()

                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-"]
                process.standardInput = inPipe
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: AuthError.executionFailed(error.localizedDescription))
                    return
                }

                if let data = appleScript.data(using: .utf8) {
                    inPipe.fileHandleForWriting.write(data)
                }
                try? inPipe.fileHandleForWriting.close()

                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                let outText = String(data: outData, encoding: .utf8) ?? ""
                let errText = String(data: errData, encoding: .utf8) ?? ""

                if process.terminationStatus == 0 {
                    continuation.resume(returning: outText.trimmingCharacters(in: .whitespacesAndNewlines))
                    return
                }

                if errText.contains("-128") || errText.lowercased().contains("canceled") || errText.contains("キャンセル") {
                    continuation.resume(throwing: AuthError.userCancelled)
                    return
                }

                continuation.resume(throwing: AuthError.executionFailed(errText.isEmpty ? "exit \(process.terminationStatus)" : errText))
            }
        }
    }

    private func buildAppleScript(for shellCommand: String) -> String {
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\" with administrator privileges\n"
    }
}
