import XCTest
@testable import ProductivityModule

final class QuickNotesServiceTests: XCTestCase {
    @MainActor
    func testCreateEditPinSearchDeleteAndPersistenceRoundTrip() {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenNotchyQuickNotesTests-\(UUID().uuidString)", isDirectory: true)
        let storageURL = tempDirectory.appendingPathComponent("notes.json", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let service = QuickNotesService(storageURL: storageURL)
        XCTAssertTrue(service.notes.isEmpty)

        let first = service.createNote(title: "Sprint Plan", content: "- Ship Focus tab")
        let second = service.createNote(title: "Grocery List", content: "- Coffee beans\n- Oat milk")

        service.updateNote(id: first.id, content: "- Ship Focus tab\n- Add unit tests")
        service.togglePin(id: first.id)

        XCTAssertEqual(service.filteredNotes.first?.id, first.id)
        XCTAssertTrue(service.filteredNotes.first?.isPinned == true)

        // Search filtering
        service.searchQuery = "coffee"
        XCTAssertEqual(service.filteredNotes.map(\.id), [second.id])
        service.searchQuery = ""

        // Persistence round-trip into a brand new service instance
        let reloaded = QuickNotesService(storageURL: storageURL)
        XCTAssertEqual(reloaded.notes.count, 2)
        XCTAssertEqual(reloaded.notes.first?.id, first.id)
        XCTAssertEqual(reloaded.notes.first?.isPinned, true)
        XCTAssertEqual(reloaded.notes.first?.content, "- Ship Focus tab\n- Add unit tests")

        // Delete and verify persistence
        reloaded.deleteNote(id: second.id)
        let afterDelete = QuickNotesService(storageURL: storageURL)
        XCTAssertEqual(afterDelete.notes.map(\.id), [first.id])
    }

    func testDisplayTitleFallbackFromMarkdownContent() {
        let note = QuickNote(title: "   ", content: "# Release Checklist\n- Verify build")
        XCTAssertEqual(note.displayTitle, "Release Checklist")

        let emptyNote = QuickNote(title: "", content: "   \n")
        XCTAssertEqual(emptyNote.displayTitle, "Untitled Note")
    }
}
