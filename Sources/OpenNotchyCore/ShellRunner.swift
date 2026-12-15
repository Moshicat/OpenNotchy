import Foundation

public struct ShellResult: Equatable, Sendable {
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32

    public var succeeded: Bool { exitCode == 0 }

    public init(stdout: String, stderr: String, exitCode: Int32) {
        self.stdout = stdout
        self.stderr = stderr
        self.exitCode = exitCode
    }
}

/// Async helper to run local macOS commands (osascript, lsof, pmset, etc.) without blocking the main actor.
public enum ShellRunner {
    public static func run(
        executable: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        currentDirectoryURL: URL? = nil
    ) async -> ShellResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                if let environment {
                    process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
                }
                if let currentDirectoryURL {
                    process.currentDirectoryURL = currentDirectoryURL
                }

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    let stdout = String(data: outData, encoding: .utf8) ?? ""
                    let stderr = String(data: errData, encoding: .utf8) ?? ""
                    continuation.resume(returning: ShellResult(stdout: stdout, stderr: stderr, exitCode: process.terminationStatus))
                } catch {
                    continuation.resume(returning: ShellResult(stdout: "", stderr: error.localizedDescription, exitCode: -1))
                }
            }
        }
    }

    public static func runAppleScript(_ script: String) async -> ShellResult {
        await run(executable: "/usr/bin/osascript", arguments: ["-e", script])
    }
}
