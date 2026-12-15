import Foundation
import Network
import OpenNotchyCore
import SwiftUI

/// Final resolution for an agent tool approval request.
public enum ApprovalDecision: String, Codable, Equatable, Sendable {
    case approved
    case denied
    case timedOut
}

/// Incoming JSON payload sent to `POST /approve`.
public struct AgentApprovalPayload: Codable, Equatable, Sendable {
    public let id: String
    public let agent: String
    public let tool: String
    public let command: String
    public let summary: String

    public init(
        id: String = UUID().uuidString,
        agent: String,
        tool: String,
        command: String,
        summary: String
    ) {
        self.id = id
        self.agent = agent
        self.tool = tool
        self.command = command
        self.summary = summary
    }

    private enum CodingKeys: String, CodingKey {
        case id, agent, tool, command, summary
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedID = try container.decodeIfPresent(String.self, forKey: .id)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = (decodedID?.isEmpty == false) ? decodedID! : UUID().uuidString
        let decodedAgent = try container.decodeIfPresent(String.self, forKey: .agent)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.agent = (decodedAgent?.isEmpty == false) ? decodedAgent! : "AI Agent"
        let decodedTool = try container.decodeIfPresent(String.self, forKey: .tool)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.tool = (decodedTool?.isEmpty == false) ? decodedTool! : "Shell"
        let decodedCommand = try container.decodeIfPresent(String.self, forKey: .command) ?? ""
        self.command = decodedCommand
        let decodedSummary = try container.decodeIfPresent(String.self, forKey: .summary)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let decodedSummary, !decodedSummary.isEmpty {
            self.summary = decodedSummary
        } else if !decodedCommand.isEmpty {
            self.summary = decodedCommand
        } else {
            self.summary = "\(self.agent) requested \(self.tool) execution"
        }
    }
}

/// Active approval request waiting for user action in the notch.
public struct PendingApproval: Identifiable, Equatable, Sendable {
    public let id: String
    public let agent: String
    public let tool: String
    public let command: String
    public let summary: String
    public let receivedAt: Date

    public init(
        id: String,
        agent: String,
        tool: String,
        command: String,
        summary: String,
        receivedAt: Date = Date()
    ) {
        self.id = id
        self.agent = agent
        self.tool = tool
        self.command = command
        self.summary = summary
        self.receivedAt = receivedAt
    }

    public init(payload: AgentApprovalPayload, receivedAt: Date = Date()) {
        self.id = payload.id
        self.agent = payload.agent
        self.tool = payload.tool
        self.command = payload.command
        self.summary = payload.summary
        self.receivedAt = receivedAt
    }
}

/// Historical record of a resolved approval request.
public struct ResolvedApproval: Identifiable, Equatable, Sendable {
    public let id: String
    public let agent: String
    public let tool: String
    public let command: String
    public let summary: String
    public let decision: ApprovalDecision
    public let resolvedAt: Date

    public init(
        pending: PendingApproval,
        decision: ApprovalDecision,
        resolvedAt: Date = Date()
    ) {
        self.id = pending.id
        self.agent = pending.agent
        self.tool = pending.tool
        self.command = pending.command
        self.summary = pending.summary
        self.decision = decision
        self.resolvedAt = resolvedAt
    }
}

/// Pure HTTP/1.1 request parser and JSON response builder for the local approvals server.
public enum ApprovalHTTPCodec {
    public struct ParsedHTTPRequest: Equatable, Sendable {
        public let method: String
        public let path: String
        public let headers: [String: String]
        public let body: Data

        public init(method: String, path: String, headers: [String: String], body: Data) {
            self.method = method
            self.path = path
            self.headers = headers
            self.body = body
        }
    }

    public enum ParseState: Equatable, Sendable {
        case incomplete
        case malformed
        case complete(ParsedHTTPRequest)
    }

    private static let crlfSeparator = Data([0x0D, 0x0A, 0x0D, 0x0A])
    private static let lfSeparator = Data([0x0A, 0x0A])

    /// Parses an HTTP/1.1 request buffer, verifying that `Content-Length` bytes are present.
    public static func parseRequest(from data: Data) -> ParseState {
        let separatorRange: Range<Data.Index>
        if let crlf = data.range(of: crlfSeparator) {
            separatorRange = crlf
        } else if let lf = data.range(of: lfSeparator) {
            separatorRange = lf
        } else {
            return .incomplete
        }

        let headerData = data.subdata(in: data.startIndex..<separatorRange.lowerBound)
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return .malformed
        }

        let lines = headerString.components(separatedBy: .newlines).filter { !$0.isEmpty }
        guard let requestLine = lines.first else {
            return .malformed
        }

        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            return .malformed
        }

        let method = String(parts[0]).uppercased()
        let rawPath = String(parts[1])
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colonIndex = line.firstIndex(of: ":") {
                let key = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }

        let bodyStart = separatorRange.upperBound
        let availableBody = data.subdata(in: bodyStart..<data.endIndex)

        if let contentLengthStr = headers["content-length"],
           let expectedLength = Int(contentLengthStr),
           expectedLength >= 0 {
            if availableBody.count < expectedLength {
                return .incomplete
            }
            let exactBody = availableBody.prefix(expectedLength)
            return .complete(
                ParsedHTTPRequest(method: method, path: path, headers: headers, body: Data(exactBody))
            )
        }

        return .complete(
            ParsedHTTPRequest(method: method, path: path, headers: headers, body: availableBody)
        )
    }

    public static func decodeApprovalPayload(from body: Data) throws -> AgentApprovalPayload {
        try JSONDecoder().decode(AgentApprovalPayload.self, from: body)
    }

    public static func buildJSONResponse(
        statusCode: Int,
        statusText: String,
        body: Data
    ) -> Data {
        let header = [
            "HTTP/1.1 \(statusCode) \(statusText)",
            "Content-Type: application/json; charset=utf-8",
            "Content-Length: \(body.count)",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var response = Data(header.utf8)
        response.append(body)
        return response
    }

    public static func buildDecisionResponse(id: String, decision: ApprovalDecision) -> Data {
        struct DecisionBody: Encodable {
            let id: String
            let decision: String
            let approved: Bool
        }
        let payload = DecisionBody(
            id: id,
            decision: decision.rawValue,
            approved: decision == .approved
        )
        let encoded = (try? JSONEncoder().encode(payload)) ?? Data("{\"approved\":false}".utf8)
        return buildJSONResponse(statusCode: 200, statusText: "OK", body: encoded)
    }

    public static func buildErrorResponse(statusCode: Int, statusText: String, message: String) -> Data {
        struct ErrorBody: Encodable {
            let error: String
        }
        let encoded = (try? JSONEncoder().encode(ErrorBody(error: message))) ?? Data("{\"error\":\"Error\"}".utf8)
        return buildJSONResponse(statusCode: statusCode, statusText: statusText, body: encoded)
    }

    public static func curlExample(port: Int) -> String {
        """
        curl -s -X POST http://127.0.0.1:\(port)/approve \\
          -H "Content-Type: application/json" \\
          -d '{"id":"req-1","agent":"Claude Code","tool":"Bash","command":"git push origin main","summary":"Push latest commits"}'
        """
    }
}

/// Lightweight local `127.0.0.1` HTTP server that holds `POST /approve` requests until the user approves or denies them in the notch.
@MainActor
public final class AgentApprovalsService: ObservableObject {
    @Published public private(set) var pendingApprovals: [PendingApproval] = []
    @Published public private(set) var recentHistory: [ResolvedApproval] = []
    @Published public private(set) var isListening: Bool = false
    @Published public private(set) var activePort: Int
    @Published public private(set) var lastError: String?

    private let settingsStore: SettingsStore?
    private weak var islandState: IslandState?
    private let listenerQueue = DispatchQueue(label: "dev.opennotchy.agentApprovals", qos: .userInitiated)
    private var listener: NWListener?
    private var responders: [String: @Sendable (ApprovalDecision) -> Void] = [:]

    public static let liveActivityID = "devai.agentApprovals"

    public init(
        settingsStore: SettingsStore? = nil,
        islandState: IslandState? = nil,
        port: Int? = nil
    ) {
        self.settingsStore = settingsStore
        self.islandState = islandState
        self.activePort = port ?? settingsStore?.agentApprovalsPort ?? 47291
    }

    deinit {
        listener?.cancel()
    }

    public var pendingCount: Int {
        pendingApprovals.count
    }

    public var curlHookExample: String {
        ApprovalHTTPCodec.curlExample(port: activePort)
    }

    public func startServer(port: Int? = nil) {
        let targetPort = port ?? settingsStore?.agentApprovalsPort ?? activePort
        stopServer()

        guard targetPort > 0 && targetPort <= 65535,
              let nwPort = NWEndpoint.Port(rawValue: UInt16(targetPort)) else {
            lastError = "Invalid port number: \(targetPort)"
            return
        }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: nwPort
        )

        do {
            let newListener = try NWListener(using: parameters)
            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isListening = true
                        self.activePort = targetPort
                        self.lastError = nil
                    case .failed(let error):
                        self.isListening = false
                        self.lastError = error.localizedDescription
                    case .cancelled:
                        self.isListening = false
                    default:
                        break
                    }
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleIncomingConnection(connection)
            }

            self.listener = newListener
            self.activePort = targetPort
            self.lastError = nil
            newListener.start(queue: listenerQueue)
        } catch {
            self.isListening = false
            self.lastError = error.localizedDescription
        }
    }

    public func stopServer() {
        listener?.cancel()
        listener = nil
        isListening = false

        let openIDs = Array(responders.keys)
        for id in openIDs {
            resolve(id: id, decision: .denied)
        }
    }

    public func approve(id: String) {
        resolve(id: id, decision: .approved)
    }

    public func deny(id: String) {
        resolve(id: id, decision: .denied)
    }

    public func resolve(id: String, decision: ApprovalDecision) {
        if let responder = responders.removeValue(forKey: id) {
            responder(decision)
        }

        if let idx = pendingApprovals.firstIndex(where: { $0.id == id }) {
            let pending = pendingApprovals.remove(at: idx)
            let resolved = ResolvedApproval(pending: pending, decision: decision)
            recentHistory.insert(resolved, at: 0)
            if recentHistory.count > 30 {
                recentHistory.removeLast(recentHistory.count - 30)
            }
        }

        syncIslandLiveActivity()
    }

    /// Enqueues a local test approval without requiring an external HTTP client.
    public func enqueueMockApproval(
        agent: String = "Claude Code",
        tool: String = "Bash",
        command: String = "swift test --filter DevAIToolsModuleTests",
        summary: String = "Run Dev & AI unit tests"
    ) {
        let payload = AgentApprovalPayload(
            id: "mock-\(UUID().uuidString.prefix(6))",
            agent: agent,
            tool: tool,
            command: command,
            summary: summary
        )
        enqueueApproval(payload, responder: nil)
    }

    public func clearHistory() {
        recentHistory.removeAll()
    }

    private func enqueueApproval(
        _ payload: AgentApprovalPayload,
        responder: (@Sendable (ApprovalDecision) -> Void)?
    ) {
        let pending = PendingApproval(payload: payload)
        if let existingIdx = pendingApprovals.firstIndex(where: { $0.id == pending.id }) {
            pendingApprovals[existingIdx] = pending
        } else {
            pendingApprovals.insert(pending, at: 0)
        }

        if let responder {
            responders[pending.id] = responder
        }

        islandState?.showHUD(
            HUDNotification(
                kind: .agentApproval,
                title: "\(pending.agent) Approval",
                subtitle: pending.summary,
                systemImage: "checkmark.shield.fill",
                duration: 4.5
            )
        )
        syncIslandLiveActivity()
    }

    private func syncIslandLiveActivity() {
        guard let islandState else { return }
        if let first = pendingApprovals.first {
            let count = pendingApprovals.count
            islandState.upsertLiveActivity(
                LiveActivityItem(
                    id: Self.liveActivityID,
                    sourceTab: .devAI,
                    title: "Approve \(first.tool)",
                    subtitle: first.agent,
                    systemImage: "checkmark.shield.fill",
                    badgeText: "\(count)",
                    priority: 95
                )
            )
        } else {
            islandState.removeLiveActivity(id: Self.liveActivityID)
        }
    }

    nonisolated private func handleIncomingConnection(_ connection: NWConnection) {
        connection.start(queue: listenerQueue)
        receiveChunk(on: connection, buffer: Data())
    }

    nonisolated private func receiveChunk(on connection: NWConnection, buffer: Data) {
        let maxRequestBytes = 65_536
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if error != nil {
                connection.cancel()
                return
            }

            var updatedBuffer = buffer
            if let data {
                updatedBuffer.append(data)
            }

            if updatedBuffer.count > maxRequestBytes {
                let errResp = ApprovalHTTPCodec.buildErrorResponse(
                    statusCode: 413,
                    statusText: "Payload Too Large",
                    message: "Request exceeded 64KB limit"
                )
                self.sendAndClose(errResp, on: connection)
                return
            }

            switch ApprovalHTTPCodec.parseRequest(from: updatedBuffer) {
            case .incomplete:
                if isComplete {
                    let errResp = ApprovalHTTPCodec.buildErrorResponse(
                        statusCode: 400,
                        statusText: "Bad Request",
                        message: "Incomplete HTTP request"
                    )
                    self.sendAndClose(errResp, on: connection)
                } else {
                    self.receiveChunk(on: connection, buffer: updatedBuffer)
                }

            case .malformed:
                let errResp = ApprovalHTTPCodec.buildErrorResponse(
                    statusCode: 400,
                    statusText: "Bad Request",
                    message: "Malformed HTTP request"
                )
                self.sendAndClose(errResp, on: connection)

            case .complete(let request):
                self.routeRequest(request, on: connection)
            }
        }
    }

    nonisolated private func routeRequest(
        _ request: ApprovalHTTPCodec.ParsedHTTPRequest,
        on connection: NWConnection
    ) {
        if request.method == "GET" && request.path == "/health" {
            let body = Data("{\"status\":\"ok\"}".utf8)
            let response = ApprovalHTTPCodec.buildJSONResponse(statusCode: 200, statusText: "OK", body: body)
            sendAndClose(response, on: connection)
            return
        }

        guard request.path == "/approve" else {
            let resp = ApprovalHTTPCodec.buildErrorResponse(
                statusCode: 404,
                statusText: "Not Found",
                message: "Expected POST /approve or GET /health"
            )
            sendAndClose(resp, on: connection)
            return
        }

        guard request.method == "POST" else {
            let resp = ApprovalHTTPCodec.buildErrorResponse(
                statusCode: 405,
                statusText: "Method Not Allowed",
                message: "Use POST /approve"
            )
            sendAndClose(resp, on: connection)
            return
        }

        let payload: AgentApprovalPayload
        do {
            payload = try ApprovalHTTPCodec.decodeApprovalPayload(from: request.body)
        } catch {
            let resp = ApprovalHTTPCodec.buildErrorResponse(
                statusCode: 400,
                statusText: "Bad Request",
                message: "Invalid JSON payload: \(error.localizedDescription)"
            )
            sendAndClose(resp, on: connection)
            return
        }

        let approvalID = payload.id
        let responder: @Sendable (ApprovalDecision) -> Void = { [weak self] decision in
            let responseData = ApprovalHTTPCodec.buildDecisionResponse(id: approvalID, decision: decision)
            self?.sendAndClose(responseData, on: connection)
        }

        Task { @MainActor [weak self] in
            self?.enqueueApproval(payload, responder: responder)
        }
    }

    nonisolated private func sendAndClose(_ data: Data, on connection: NWConnection) {
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
