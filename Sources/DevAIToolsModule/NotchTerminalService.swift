import Foundation
import OpenNotchyCore
import SwiftUI

/// Single command execution result displayed in the notch terminal.
public struct TerminalOutputEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let command: String
    public let output: String
    public let exitCode: Int32
    public let timestamp: Date
    public let durationMs: Int

    public var succeeded: Bool { exitCode == 0 }

    public init(
        id: UUID = UUID(),
        command: String,
        output: String,
        exitCode: Int32,
        timestamp: Date = Date(),
        durationMs: Int = 0
    ) {
        self.id = id
        self.command = command
        self.output = output
        self.exitCode = exitCode
        self.timestamp = timestamp
        self.durationMs = durationMs
    }
}

/// Active TCP listening process discovered by `lsof`.
public struct ListeningPortInfo: Identifiable, Equatable, Sendable {
    public var id: String { "\(pid)-\(port)-\(address)" }
    public let command: String
    public let pid: Int32
    public let user: String
    public let address: String
    public let port: Int
    public let rawEndpoint: String

    public init(
        command: String,
        pid: Int32,
        user: String,
        address: String,
        port: Int,
        rawEndpoint: String
    ) {
        self.command = command
        self.pid = pid
        self.user = user
        self.address = address
        self.port = port
        self.rawEndpoint = rawEndpoint
    }
}

/// Pure parsing utilities for ANSI terminal output and `lsof` listening ports.
public enum TerminalParser {
    private static let csiRegex = try? NSRegularExpression(
        pattern: "\u{001B}\\[[0-9;?]*[ -/]*[@-~]",
        options: []
    )
    private static let oscRegex = try? NSRegularExpression(
        pattern: "\u{001B}\\][^\u{0007}\u{001B}]*(?:\u{0007}|\u{001B}\\\\)",
        options: []
    )

    /// Strips ANSI CSI/OSC escape sequences and normalizes carriage returns.
    public static func stripANSI(_ text: String) -> String {
        var result = text
        if let oscRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = oscRegex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        if let csiRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = csiRegex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        result = result.replacingOccurrences(of: "\r\n", with: "\n")
        result = result.replacingOccurrences(of: "\r", with: "")
        return result
    }

    /// Parses output from `lsof -iTCP -sTCP:LISTEN -P -n`.
    public static func parseLsofOutput(_ output: String) -> [ListeningPortInfo] {
        var seen = Set<String>()
        var results: [ListeningPortInfo] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("COMMAND") { continue }

            let columns = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard columns.count >= 9 else { continue }

            let command = String(columns[0]).replacingOccurrences(of: "\\x20", with: " ")
            guard let pid = Int32(columns[1]) else { continue }
            let user = String(columns[2])

            let nameTokens = columns[8...].map(String.init)
            guard let endpointToken = nameTokens.first(where: { $0.contains(":") }) else { continue }

            guard let lastColon = endpointToken.lastIndex(of: ":") else { continue }
            let addressPart = String(endpointToken[..<lastColon])
            let portPart = String(endpointToken[endpointToken.index(after: lastColon)...])
            guard let port = Int(portPart), port > 0 && port <= 65535 else { continue }

            let dedupKey = "\(pid):\(port):\(addressPart)"
            guard !seen.contains(dedupKey) else { continue }
            seen.insert(dedupKey)

            results.append(
                ListeningPortInfo(
                    command: command,
                    pid: pid,
                    user: user,
                    address: addressPart,
                    port: port,
                    rawEndpoint: endpointToken
                )
            )
        }

        return results.sorted { lhs, rhs in
            if lhs.port != rhs.port { return lhs.port < rhs.port }
            return lhs.pid < rhs.pid
        }
    }
}

/// Embedded quick command runner and busy TCP port finder/killer for the notch.
@MainActor
public final class NotchTerminalService: ObservableObject {
    @Published public var commandInput: String = ""
    @Published public private(set) var entries: [TerminalOutputEntry] = []
    @Published public private(set) var commandHistory: [String] = []
    @Published public private(set) var isRunningCommand: Bool = false
    @Published public private(set) var currentWorkingDirectory: URL
    @Published public private(set) var listeningPorts: [ListeningPortInfo] = []
    @Published public private(set) var isLoadingPorts: Bool = false
    @Published public private(set) var portError: String?

    private var historyCursor: Int?

    public init(initialDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.currentWorkingDirectory = initialDirectory
    }

    public func runCommand(_ rawCommand: String? = nil) async {
        let candidate = (rawCommand ?? commandInput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty, !isRunningCommand else { return }

        if rawCommand == nil {
            commandInput = ""
        }
        recordHistory(candidate)

        if candidate == "clear" {
            entries.removeAll()
            return
        }

        if candidate == "cd" || candidate.hasPrefix("cd ") {
            handleChangeDirectory(candidate)
            return
        }

        isRunningCommand = true
        let startTime = Date()
        let result = await ShellRunner.run(
            executable: "/bin/zsh",
            arguments: ["-lc", candidate],
            currentDirectoryURL: currentWorkingDirectory
        )
        let elapsedMs = Int(Date().timeIntervalSince(startTime) * 1000.0)
        isRunningCommand = false

        let cleanOut = TerminalParser.stripANSI(result.stdout).trimmingCharacters(in: .newlines)
        let cleanErr = TerminalParser.stripANSI(result.stderr).trimmingCharacters(in: .newlines)

        let combined: String
        switch (cleanOut.isEmpty, cleanErr.isEmpty) {
        case (false, false):
            combined = "\(cleanOut)\n\(cleanErr)"
        case (false, true):
            combined = cleanOut
        case (true, false):
            combined = cleanErr
        case (true, true):
            combined = result.succeeded ? "(no output)" : "(exit code \(result.exitCode))"
        }

        appendEntry(
            TerminalOutputEntry(
                command: candidate,
                output: combined,
                exitCode: result.exitCode,
                durationMs: max(0, elapsedMs)
            )
        )
    }

    public func navigateHistoryUp() {
        guard !commandHistory.isEmpty else { return }
        if let cursor = historyCursor {
            let next = max(0, cursor - 1)
            historyCursor = next
            commandInput = commandHistory[next]
        } else {
            let last = commandHistory.count - 1
            historyCursor = last
            commandInput = commandHistory[last]
        }
    }

    public func navigateHistoryDown() {
        guard let cursor = historyCursor else { return }
        if cursor + 1 < commandHistory.count {
            let next = cursor + 1
            historyCursor = next
            commandInput = commandHistory[next]
        } else {
            historyCursor = nil
            commandInput = ""
        }
    }

    public func clearOutput() {
        entries.removeAll()
    }

    public func refreshPorts() async {
        guard !isLoadingPorts else { return }
        isLoadingPorts = true
        portError = nil

        var result = await ShellRunner.run(
            executable: "/usr/sbin/lsof",
            arguments: ["-iTCP", "-sTCP:LISTEN", "-P", "-n"]
        )
        if result.exitCode == -1 {
            result = await ShellRunner.run(
                executable: "/bin/zsh",
                arguments: ["-lc", "lsof -iTCP -sTCP:LISTEN -P -n"]
            )
        }

        isLoadingPorts = false

        if !result.stdout.isEmpty {
            listeningPorts = TerminalParser.parseLsofOutput(result.stdout)
        } else if result.succeeded {
            listeningPorts = []
        } else {
            portError = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @discardableResult
    public func killPort(_ portInfo: ListeningPortInfo, force: Bool = false) async -> Bool {
        let signal = force ? "-KILL" : "-TERM"
        let result = await ShellRunner.run(
            executable: "/bin/kill",
            arguments: [signal, "\(portInfo.pid)"]
        )
        if !result.succeeded {
            portError = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            portError = nil
        }
        await refreshPorts()
        return result.succeeded
    }

    private func recordHistory(_ command: String) {
        if commandHistory.last != command {
            commandHistory.append(command)
            if commandHistory.count > 100 {
                commandHistory.removeFirst(commandHistory.count - 100)
            }
        }
        historyCursor = nil
    }

    private func handleChangeDirectory(_ command: String) {
        let arg = command.dropFirst(2).trimmingCharacters(in: .whitespaces)
        let targetURL: URL
        if arg.isEmpty || arg == "~" {
            targetURL = FileManager.default.homeDirectoryForCurrentUser
        } else if arg.hasPrefix("~/") {
            let relative = String(arg.dropFirst(2))
            targetURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(relative)
        } else if arg.hasPrefix("/") {
            targetURL = URL(fileURLWithPath: arg)
        } else {
            targetURL = currentWorkingDirectory.appendingPathComponent(arg).standardizedFileURL
        }

        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: targetURL.path, isDirectory: &isDir), isDir.boolValue {
            currentWorkingDirectory = targetURL.standardizedFileURL
            appendEntry(
                TerminalOutputEntry(
                    command: command,
                    output: currentWorkingDirectory.path,
                    exitCode: 0,
                    durationMs: 0
                )
            )
        } else {
            appendEntry(
                TerminalOutputEntry(
                    command: command,
                    output: "cd: no such directory: \(arg)",
                    exitCode: 1,
                    durationMs: 0
                )
            )
        }
    }

    private func appendEntry(_ entry: TerminalOutputEntry) {
        entries.append(entry)
        if entries.count > 50 {
            entries.removeFirst(entries.count - 50)
        }
    }
}
