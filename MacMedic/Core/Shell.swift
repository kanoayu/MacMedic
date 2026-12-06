import Foundation
import Darwin

enum ExecutionOutcome: Sendable {
    case success
    case failure(Int32)
}

nonisolated struct ShellResult: Sendable {
    let output: String
    let error: String
    let exitCode: Int32

    var outcome: ExecutionOutcome {
        exitCode == 0 ? .success : .failure(exitCode)
    }

    var succeeded: Bool {
        exitCode == 0
    }
}

nonisolated enum Shell {
    @discardableResult
    static func run(_ command: String) -> ShellResult {
        let process = Process()
        let outPipe = Pipe()
        let errPipe = Pipe()

        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", command]
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return ShellResult(output: "", error: error.localizedDescription, exitCode: -1)
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let outText = (String(data: outData, encoding: .utf8) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let errText = (String(data: errData, encoding: .utf8) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return ShellResult(output: outText, error: errText, exitCode: process.terminationStatus)
    }

    static func runAsync(_ command: String) async -> ShellResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: run(command))
            }
        }
    }

    static func quote(_ raw: String) -> String {
        "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: - Darwin Per-User Temp & Cache Directories

nonisolated enum DarwinPaths {
    static var userTempDir: String {
        resolveConfstr(_CS_DARWIN_USER_TEMP_DIR) ?? NSTemporaryDirectory()
    }

    static var userCacheDir: String? {
        resolveConfstr(_CS_DARWIN_USER_CACHE_DIR)
    }

    private static func resolveConfstr(_ name: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let len = confstr(name, &buffer, buffer.count)
        guard len > 0 else { return nil }

        let raw = String(cString: buffer)
        let trimmed = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Byte Formatting

extension Int64 {
    var humanReadable: String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(Swift.max(0, self))
        var index = 0

        while value >= 1024.0 && index < units.count - 1 {
            value /= 1024.0
            index += 1
        }

        if index == 0 {
            return "\(Int(value)) B"
        }
        return String(format: "%.1f %@", value, units[index])
    }
}

extension Int {
    var humanReadable: String {
        Int64(self).humanReadable
    }
}
