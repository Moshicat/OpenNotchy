import XCTest
@testable import ProductivityModule

final class CalendarTasksServiceTests: XCTestCase {
    func testExtractsZoomMeetingURLFromNotes() {
        let notes = "Weekly sync.\nJoin Zoom Meeting:\nhttps://us02web.zoom.us/j/84512349876?pwd=secret"
        let url = MeetingLinkExtractor.extractJoinURL(from: [nil, notes])
        XCTAssertEqual(url?.host, "us02web.zoom.us")
        XCTAssertTrue(url?.path.hasPrefix("/j/84512349876") == true)
    }

    func testExtractsGoogleMeetURLFromLocation() {
        let url = MeetingLinkExtractor.extractJoinURL(from: ["https://meet.google.com/abc-defg-hij", nil])
        XCTAssertEqual(url?.absoluteString, "https://meet.google.com/abc-defg-hij")
    }

    func testExtractsMicrosoftTeamsURL() {
        let notes = "Click here to join: https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc/0"
        let url = MeetingLinkExtractor.extractJoinURL(from: [notes])
        XCTAssertEqual(url?.host, "teams.microsoft.com")
    }

    func testExtractsZoomCustomSchemeURL() {
        let notes = "Direct app link: zoommtg://zoom.us/join?confno=123456789"
        let url = MeetingLinkExtractor.extractJoinURL(from: [notes])
        XCTAssertEqual(url?.scheme, "zoommtg")
    }

    func testIgnoresNonMeetingURLs() {
        let notes = "Agenda doc: https://example.com/agenda and https://github.com/Moshicat/OpenNotchy"
        let url = MeetingLinkExtractor.extractJoinURL(from: [notes])
        XCTAssertNil(url)
    }

    func testPrefersExplicitSupportedMeetingURL() {
        let explicit = URL(string: "https://meet.google.com/xyz-uvwx-yz1")!
        let notes = "Fallback: https://zoom.us/j/99999999"
        let url = MeetingLinkExtractor.extractJoinURL(from: [notes], explicitURL: explicit)
        XCTAssertEqual(url, explicit)
    }

    func testRelativeMeetingSummaryFormatting() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let inFifteenMinutes = CalendarMeetingItem(
            id: "1",
            title: "Design Review",
            startDate: now.addingTimeInterval(15 * 60),
            endDate: now.addingTimeInterval(45 * 60)
        )
        XCTAssertEqual(inFifteenMinutes.relativeSummary(from: now), "Next meeting in 15m")

        let inTwoHours = CalendarMeetingItem(
            id: "2",
            title: "All Hands",
            startDate: now.addingTimeInterval(130 * 60),
            endDate: now.addingTimeInterval(190 * 60)
        )
        XCTAssertEqual(inTwoHours.relativeSummary(from: now), "Next meeting in 2h 10m")

        let ongoing = CalendarMeetingItem(
            id: "3",
            title: "Standup",
            startDate: now.addingTimeInterval(-5 * 60),
            endDate: now.addingTimeInterval(10 * 60)
        )
        XCTAssertEqual(ongoing.relativeSummary(from: now), "In progress · 10m left")
    }
}
