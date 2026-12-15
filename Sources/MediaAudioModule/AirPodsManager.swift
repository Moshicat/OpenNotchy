import AppKit
import Foundation
import Combine
import IOBluetooth
import OpenNotchyCore

public struct HeadphoneBattery: Equatable, Sendable {
    public var left: Int?
    public var right: Int?
    public var caseLevel: Int?
    public var combined: Int?
    public var summary: String {
        let parts = [left.map { "L \($0)%" }, right.map { "R \($0)%" },
                     caseLevel.map { "Case \($0)%" }, combined.map { "\($0)%" }].compactMap { $0 }
        return parts.isEmpty ? "Battery unavailable" : parts.joined(separator: " · ")
    }
    public init(left: Int? = nil, right: Int? = nil, caseLevel: Int? = nil, combined: Int? = nil) {
        self.left = left; self.right = right; self.caseLevel = caseLevel; self.combined = combined
    }
}

public struct ConnectedHeadphones: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public var battery: HeadphoneBattery
    public init(id: String, name: String, battery: HeadphoneBattery = HeadphoneBattery()) {
        self.id = id; self.name = name; self.battery = battery
    }
}

@MainActor
public final class AirPodsManager: ObservableObject {
    @Published public private(set) var headphones: [ConnectedHeadphones] = []
    @Published public private(set) var errorMessage: String?
    public var hudEnabled = true
    private weak var islandState: IslandState?
    private var task: Task<Void, Never>?
    private var isRefreshing = false

    public init(islandState: IslandState? = nil) { self.islandState = islandState }
    public func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
    }
    public func stop() { task?.cancel(); task = nil }
    deinit { task?.cancel() }

    public func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter {
            let name = ($0.name ?? "").lowercased()
            return $0.isConnected() && (name.contains("airpods") || name.contains("beats"))
        }
        let oldIDs = Set(headphones.map(\.id))
        var connected = devices.map { ConnectedHeadphones(id: $0.addressString ?? $0.name ?? "headphones", name: $0.name ?? "Headphones") }
        if !connected.isEmpty {
            let result = await ShellRunner.run(executable: "/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType", "-json", "-detailLevel", "basic"])
            if result.succeeded, let data = result.stdout.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) {
                for index in connected.indices {
                    if let info = Self.findDevice(named: connected[index].name, in: object) {
                        connected[index].battery = HeadphoneBattery(
                            left: Self.percentage(info["device_batteryLevelLeft"]),
                            right: Self.percentage(info["device_batteryLevelRight"]),
                            caseLevel: Self.percentage(info["device_batteryLevelCase"]),
                            combined: Self.percentage(info["device_batteryLevel"])
                        )
                    }
                }
                errorMessage = nil
            } else {
                errorMessage = "Bluetooth battery details are unavailable."
            }
        }
        guard !Task.isCancelled else { return }
        headphones = connected
        if hudEnabled {
            for item in connected where !oldIDs.contains(item.id) {
                let level = item.battery.combined ?? item.battery.left ?? item.battery.right
                islandState?.showHUD(HUDNotification(kind: .airpods, title: item.name, subtitle: item.battery.summary,
                                                    systemImage: "airpodspro", progress: level.map { Double($0) / 100 }))
            }
        }
    }

    private static func percentage(_ value: Any?) -> Int? {
        guard let value else { return nil }
        let text = String(describing: value).replacingOccurrences(of: "%", with: "")
        guard let number = Int(text.trimmingCharacters(in: .whitespaces)), (0...100).contains(number) else { return nil }
        return number
    }
    private static func findDevice(named name: String, in object: Any) -> [String: Any]? {
        if let dictionary = object as? [String: Any] {
            if let result = dictionary[name] as? [String: Any] { return result }
            for value in dictionary.values {
                if let result = findDevice(named: name, in: value) { return result }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let result = findDevice(named: name, in: value) { return result }
            }
        }
        return nil
    }
}
