import Foundation
import Combine

public struct QuickNote: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var content: String
    public var isPinned: Bool
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String = "",
        content: String = "",
        isPinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var displayTitle: String {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            return trimmedTitle
        }
        let firstLine = content
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty })
        if let firstLine {
            let cleaned = firstLine.replacingOccurrences(of: #"^#+\s*"#, with: "", options: .regularExpression)
            if !cleaned.isEmpty {
                return cleaned
            }
        }
        return "Untitled Note"
    }
}

/// Persistent multi-note markdown scratchpad backed by Application Support (OpenNotchy/notes.json).
@MainActor
public final class QuickNotesService: ObservableObject {
    @Published public private(set) var notes: [QuickNote] = []
    @Published public var selectedNoteID: UUID?
    @Published public var searchQuery: String = ""
    @Published public private(set) var lastErrorMessage: String?

    public let storageURL: URL
    private let fileManager: FileManager

    public init(storageURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.storageURL = appSupport
                .appendingPathComponent("OpenNotchy", isDirectory: true)
                .appendingPathComponent("notes.json", isDirectory: false)
        }
        load()
    }

    public var filteredNotes: [QuickNote] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching: [QuickNote]
        if query.isEmpty {
            matching = notes
        } else {
            matching = notes.filter { note in
                note.title.localizedCaseInsensitiveContains(query) ||
                note.content.localizedCaseInsensitiveContains(query)
            }
        }
        return Self.sortNotes(matching)
    }

    public var selectedNote: QuickNote? {
        guard let selectedNoteID else { return filteredNotes.first }
        return notes.first(where: { $0.id == selectedNoteID })
    }

    @discardableResult
    public func createNote(
        title: String = "",
        content: String = "",
        isPinned: Bool = false
    ) -> QuickNote {
        let now = Date()
        let note = QuickNote(
            title: title,
            content: content,
            isPinned: isPinned,
            createdAt: now,
            updatedAt: now
        )
        notes.insert(note, at: 0)
        notes = Self.sortNotes(notes)
        selectedNoteID = note.id
        save()
        return note
    }

    public func updateNote(id: UUID, title: String? = nil, content: String? = nil) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        if let title {
            notes[idx].title = title
        }
        if let content {
            notes[idx].content = content
        }
        notes[idx].updatedAt = Date()
        notes = Self.sortNotes(notes)
        save()
    }

    public func togglePin(id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].isPinned.toggle()
        notes[idx].updatedAt = Date()
        notes = Self.sortNotes(notes)
        save()
    }

    public func deleteNote(id: UUID) {
        notes.removeAll { $0.id == id }
        if selectedNoteID == id {
            selectedNoteID = filteredNotes.first?.id
        }
        save()
    }

    public func load() {
        lastErrorMessage = nil
        guard fileManager.fileExists(atPath: storageURL.path) else {
            notes = []
            selectedNoteID = nil
            return
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode([QuickNote].self, from: data)
            notes = Self.sortNotes(decoded)
            if selectedNoteID == nil || !notes.contains(where: { $0.id == selectedNoteID }) {
                selectedNoteID = notes.first?.id
            }
        } catch {
            lastErrorMessage = "Failed to load notes: \(error.localizedDescription)"
        }
    }

    public func save() {
        lastErrorMessage = nil
        do {
            let directory = storageURL.deletingLastPathComponent()
            if !fileManager.fileExists(atPath: directory.path) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(notes)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            lastErrorMessage = "Failed to save notes: \(error.localizedDescription)"
        }
    }

    private static func sortNotes(_ list: [QuickNote]) -> [QuickNote] {
        list.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.createdAt > rhs.createdAt
        }
    }
}
