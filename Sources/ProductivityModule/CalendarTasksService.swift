import Foundation
import Combine
import EventKit
import AppKit

public enum EventKitAccessStatus: String, Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted
}

public struct CalendarMeetingItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let location: String?
    public let calendarTitle: String
    public let joinURL: URL?

    public init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        location: String? = nil,
        calendarTitle: String = "Calendar",
        joinURL: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.location = location
        self.calendarTitle = calendarTitle
        self.joinURL = joinURL
    }

    public func isHappening(at now: Date = Date()) -> Bool {
        startDate <= now && endDate > now
    }

    public func relativeSummary(from now: Date = Date()) -> String {
        if isHappening(at: now) {
            let minsLeft = max(1, Int(ceil(endDate.timeIntervalSince(now) / 60)))
            return "In progress · \(minsLeft)m left"
        }
        let delta = startDate.timeIntervalSince(now)
        if delta <= 60 {
            return "Next meeting starting now"
        }
        let totalMinutes = Int(ceil(delta / 60))
        if totalMinutes < 60 {
            return "Next meeting in \(totalMinutes)m"
        }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if minutes == 0 {
            return "Next meeting in \(hours)h"
        }
        return "Next meeting in \(hours)h \(minutes)m"
    }
}

public struct ReminderTaskItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let isCompleted: Bool
    public let dueDate: Date?
    public let listTitle: String
    public let priority: Int

    public init(
        id: String,
        title: String,
        isCompleted: Bool = false,
        dueDate: Date? = nil,
        listTitle: String = "Reminders",
        priority: Int = 0
    ) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.dueDate = dueDate
        self.listTitle = listTitle
        self.priority = priority
    }
}

/// Extracts Zoom, Google Meet, and Microsoft Teams join URLs from calendar fields.
public enum MeetingLinkExtractor {
    public static func extractJoinURL(from texts: [String?], explicitURL: URL? = nil) -> URL? {
        if let explicitURL, isSupportedMeetingURL(explicitURL) {
            return explicitURL
        }

        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

        for rawText in texts {
            guard let text = rawText, !text.isEmpty else { continue }

            if let zoomSchemeURL = extractCustomSchemeURL(from: text, scheme: "zoommtg://") {
                return zoomSchemeURL
            }

            if let detector {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                let matches = detector.matches(in: text, options: [], range: range)
                for match in matches {
                    if let url = match.url, isSupportedMeetingURL(url) {
                        return url
                    }
                }
            }
        }

        return nil
    }

    public static func isSupportedMeetingURL(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "zoommtg" {
            return true
        }
        guard scheme == "http" || scheme == "https" else {
            return false
        }
        guard let host = url.host?.lowercased() else {
            return false
        }
        let path = url.path.lowercased()

        // Zoom
        if host == "zoom.us" || host.hasSuffix(".zoom.us") {
            return path.hasPrefix("/j/") || path.hasPrefix("/my/") || path.hasPrefix("/w/") || path.hasPrefix("/s/")
        }

        // Google Meet
        if host == "meet.google.com" {
            return path.count > 1
        }

        // Microsoft Teams
        if host == "teams.microsoft.com" || host == "teams.live.com" || host == "gov.teams.microsoft.us" {
            return path.contains("meetup-join") || path.hasPrefix("/meet/")
        }

        return false
    }

    private static func extractCustomSchemeURL(from text: String, scheme: String) -> URL? {
        guard let startRange = text.range(of: scheme, options: .caseInsensitive) else {
            return nil
        }
        let substring = text[startRange.lowerBound...]
        let token = substring.prefix { !$0.isWhitespace && $0 != ">" && $0 != "\"" && $0 != ")" }
        return URL(string: String(token))
    }
}

/// Manages EventKit calendar events and reminders tasks gracefully across macOS 13+.
@MainActor
public final class CalendarTasksService: ObservableObject {
    @Published public private(set) var calendarAccess: EventKitAccessStatus
    @Published public private(set) var remindersAccess: EventKitAccessStatus
    @Published public private(set) var upcomingMeetings: [CalendarMeetingItem] = []
    @Published public private(set) var tasks: [ReminderTaskItem] = []
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var lastErrorMessage: String?

    private let eventStore: EKEventStore

    public init(eventStore: EKEventStore = EKEventStore()) {
        self.eventStore = eventStore
        self.calendarAccess = Self.mapAuthorizationStatus(EKEventStore.authorizationStatus(for: .event))
        self.remindersAccess = Self.mapAuthorizationStatus(EKEventStore.authorizationStatus(for: .reminder))
    }

    public var nextMeeting: CalendarMeetingItem? {
        let now = Date()
        return upcomingMeetings.first(where: { !$0.isAllDay && $0.endDate > now }) ?? upcomingMeetings.first
    }

    public func nextMeetingSummary(from now: Date = Date()) -> String? {
        nextMeeting?.relativeSummary(from: now)
    }

    public func requestCalendarAccess() async {
        lastErrorMessage = nil
        do {
            let granted = try await requestEventAccess()
            calendarAccess = granted ? .authorized : Self.mapAuthorizationStatus(EKEventStore.authorizationStatus(for: .event))
            if granted {
                refreshMeetings()
            }
        } catch {
            lastErrorMessage = error.localizedDescription
            calendarAccess = Self.mapAuthorizationStatus(EKEventStore.authorizationStatus(for: .event))
        }
    }

    public func requestRemindersAccess() async {
        lastErrorMessage = nil
        do {
            let granted = try await requestReminderAccess()
            remindersAccess = granted ? .authorized : Self.mapAuthorizationStatus(EKEventStore.authorizationStatus(for: .reminder))
            if granted {
                await refreshTasks()
            }
        } catch {
            lastErrorMessage = error.localizedDescription
            remindersAccess = Self.mapAuthorizationStatus(EKEventStore.authorizationStatus(for: .reminder))
        }
    }

    public func requestAllAccess() async {
        await requestCalendarAccess()
        await requestRemindersAccess()
    }

    public func refreshAll() async {
        isLoading = true
        defer { isLoading = false }

        calendarAccess = Self.mapAuthorizationStatus(EKEventStore.authorizationStatus(for: .event))
        remindersAccess = Self.mapAuthorizationStatus(EKEventStore.authorizationStatus(for: .reminder))

        if calendarAccess == .authorized {
            refreshMeetings()
        }
        if remindersAccess == .authorized {
            await refreshTasks()
        }
    }

    public func refreshMeetings(windowHours: Int = 24) {
        calendarAccess = Self.mapAuthorizationStatus(EKEventStore.authorizationStatus(for: .event))
        guard calendarAccess == .authorized else {
            upcomingMeetings = []
            return
        }

        let now = Date()
        let end = now.addingTimeInterval(TimeInterval(max(1, windowHours) * 3600))
        let predicate = eventStore.predicateForEvents(withStart: now, end: end, calendars: nil)
        let events = eventStore.events(matching: predicate)

        upcomingMeetings = events
            .filter { $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .prefix(8)
            .map { event in
                let joinURL = MeetingLinkExtractor.extractJoinURL(
                    from: [event.location, event.notes],
                    explicitURL: event.url
                )
                let rawTitle: String? = event.title
                let resolvedTitle = (rawTitle?.isEmpty == false) ? (rawTitle ?? "Untitled Meeting") : "Untitled Meeting"
                let calendarTitle: String? = event.calendar?.title
                return CalendarMeetingItem(
                    id: event.eventIdentifier ?? UUID().uuidString,
                    title: resolvedTitle,
                    startDate: event.startDate,
                    endDate: event.endDate,
                    isAllDay: event.isAllDay,
                    location: event.location,
                    calendarTitle: calendarTitle ?? "Calendar",
                    joinURL: joinURL
                )
            }
    }

    public func refreshTasks() async {
        remindersAccess = Self.mapAuthorizationStatus(EKEventStore.authorizationStatus(for: .reminder))
        guard remindersAccess == .authorized else {
            tasks = []
            return
        }

        let predicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: nil,
            calendars: nil
        )
        let store = eventStore
        let fetched: [ReminderTaskItem] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let items = (reminders ?? []).map { reminder in
                    let dueDate = reminder.dueDateComponents?.date
                    let rawTitle: String? = reminder.title
                    let resolvedTitle = (rawTitle?.isEmpty == false) ? (rawTitle ?? "Untitled Task") : "Untitled Task"
                    let listTitle: String? = reminder.calendar?.title
                    return ReminderTaskItem(
                        id: reminder.calendarItemIdentifier,
                        title: resolvedTitle,
                        isCompleted: reminder.isCompleted,
                        dueDate: dueDate,
                        listTitle: listTitle ?? "Reminders",
                        priority: reminder.priority
                    )
                }
                .sorted { lhs, rhs in
                    switch (lhs.dueDate, rhs.dueDate) {
                    case let (l?, r?): return l < r
                    case (_?, nil): return true
                    case (nil, _?): return false
                    case (nil, nil): return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                    }
                }
                continuation.resume(returning: items)
            }
        }
        tasks = fetched
    }

    public func toggleTask(_ task: ReminderTaskItem) async {
        guard remindersAccess == .authorized else { return }
        guard let reminder = eventStore.calendarItem(withIdentifier: task.id) as? EKReminder else {
            return
        }
        reminder.isCompleted = !task.isCompleted
        do {
            try eventStore.save(reminder, commit: true)
            await refreshTasks()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func addTask(title: String, dueDate: Date? = nil) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, remindersAccess == .authorized else { return }

        guard let defaultCalendar = eventStore.defaultCalendarForNewReminders() else {
            lastErrorMessage = "No default Reminders list is available."
            return
        }

        let reminder = EKReminder(eventStore: eventStore)
        reminder.title = trimmed
        reminder.calendar = defaultCalendar
        if let dueDate {
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: dueDate
            )
        }

        do {
            try eventStore.save(reminder, commit: true)
            await refreshTasks()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func openMeetingURL(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    private func requestEventAccess() async throws -> Bool {
        if #available(macOS 14.0, *) {
            return try await eventStore.requestFullAccessToEvents()
        } else {
            let store = eventStore
            return try await withCheckedThrowingContinuation { continuation in
                store.requestAccess(to: .event) { granted, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: granted)
                    }
                }
            }
        }
    }

    private func requestReminderAccess() async throws -> Bool {
        if #available(macOS 14.0, *) {
            return try await eventStore.requestFullAccessToReminders()
        } else {
            let store = eventStore
            return try await withCheckedThrowingContinuation { continuation in
                store.requestAccess(to: .reminder) { granted, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: granted)
                    }
                }
            }
        }
    }

    private static func mapAuthorizationStatus(_ status: EKAuthorizationStatus) -> EventKitAccessStatus {
        if #available(macOS 14.0, *) {
            switch status {
            case .fullAccess:
                return .authorized
            case .denied, .writeOnly:
                return .denied
            case .restricted:
                return .restricted
            case .notDetermined:
                return .notDetermined
            @unknown default:
                return .denied
            }
        } else {
            switch status {
            case .authorized:
                return .authorized
            case .denied:
                return .denied
            case .restricted:
                return .restricted
            case .notDetermined:
                return .notDetermined
            @unknown default:
                return .denied
            }
        }
    }
}
