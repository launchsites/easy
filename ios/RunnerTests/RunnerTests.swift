import EventKit
import Flutter
import Testing
import UIKit
import XCTest
@testable import Runner

struct RunnerTests {

  func testExample() {
    // If you add code to the Runner application, consider adding tests here.
    // See https://developer.apple.com/xcode/swift-testing/ for more information about using
    // Swift Testing.
  }

}

#if targetEnvironment(simulator)
final class EventKitSimulatorReadTests: XCTestCase {
  @MainActor
  func testReadsOnlySyntheticCalendars() async throws {
    let environment = ProcessInfo.processInfo.environment
    guard let fixture = environment["EASY_EVENTKIT_FIXTURE_DEVICE"],
          let expected = UUID(uuidString: fixture) else {
      throw XCTSkip("Use the opt-in EventKit smoke with a disposable simulator.")
    }
    let knownDevice = environment["SIMULATOR_UDID"].flatMap(UUID.init(uuidString:))
    let homeDevices = NSHomeDirectory().split(separator: "/").compactMap {
      UUID(uuidString: String($0))
    }
    guard knownDevice == expected || homeDevices.contains(expected) else {
      XCTFail("The test host is outside the designated disposable simulator.")
      return
    }

    let bridge = EventKitCalendarBridge()
    let permission = try await invoke(bridge, "accessStatus") as? String
    guard permission == "full" else {
      let failure = "Full EventKit access is required. Simulator reported \(permission ?? "unknown")."
      try report(["permission": permission ?? "unknown", "failure": failure])
      XCTFail(failure)
      return
    }

    let store = EKEventStore()
    let fixtureSourceTypes: [EKSourceType] = [.local, .birthdays, .subscribed]
    guard store.sources.allSatisfy({ fixtureSourceTypes.contains($0.sourceType) }) else {
      XCTFail("The disposable simulator has a configured calendar account.")
      return
    }
    guard let local = store.sources.first(where: { $0.sourceType == .local }) else {
      let failure = "The fresh simulator exposes no local EventKit calendar source."
      try report(["permission": "full", "localCalendars": 0, "failure": failure])
      XCTFail(failure)
      return
    }
    let label = "Easy EventKit fixture \(UUID().uuidString)"
    var calendarIDs: [String] = []
    defer {
      for id in calendarIDs {
        guard let calendar = store.calendar(withIdentifier: id),
              calendar.source?.sourceType == .local,
              calendar.title.hasPrefix(label) else { continue }
        do {
          try store.removeCalendar(calendar, commit: true)
        } catch {
          XCTFail("Could not remove a synthetic simulator calendar.")
        }
      }
    }

    let first = try makeCalendar(in: store, source: local, title: "\(label) A")
    calendarIDs.append(first.calendarIdentifier)
    let second = try makeCalendar(in: store, source: local, title: "\(label) B")
    calendarIDs.append(second.calendarIdentifier)
    var civil = Calendar(identifier: .gregorian)
    civil.timeZone = .autoupdatingCurrent
    let start = try XCTUnwrap(civil.date(from: DateComponents(year: 2026, month: 12, day: 1)))
    let end = try XCTUnwrap(civil.date(byAdding: .day, value: 14, to: start))
    let allDayStart = try XCTUnwrap(civil.date(byAdding: .day, value: 1, to: start))
    let allDayEnd = try XCTUnwrap(civil.date(byAdding: .day, value: 2, to: start))

    try save(store, first, label + " timed", start + 3600, start + 5400)
    try save(store, first, label + " all-day", allDayStart, allDayEnd, allDay: true)
    try save(store, first, label + " weekly", allDayStart + 3600, allDayStart + 5400,
             recurring: true)
    try save(store, first, label + " ends at start", start - 3600, start)
    try save(store, first, label + " starts at end", end, end + 3600)
    try save(store, second, label + " another calendar", start + 3600, start + 5400)
    let supportsFree = first.supportedEventAvailabilities.contains(.free)
    if supportsFree {
      try save(store, first, label + " free", start + 7200, start + 9000, availability: .free)
    }

    let marginStart = start - 86400
    let marginEnd = end + 86400
    let before = try readFixture(store, calendarIDs, from: marginStart, to: marginEnd)
    XCTAssertEqual(before.count, supportsFree ? 8 : 7)
    let sourceResult = try await invoke(bridge, "calendars")
    let rows = try XCTUnwrap(sourceResult as? [[String: Any]])
    let keys = try calendarIDs.map { id in
      let row = try XCTUnwrap(rows.first(where: { $0["calendarId"] as? String == id }))
      let account = try XCTUnwrap(row["accountId"] as? String)
      XCTAssertEqual(account, local.sourceIdentifier)
      XCTAssertTrue((row["name"] as? String)?.hasPrefix(label) == true)
      XCTAssertEqual(row["canWrite"] as? Bool, true)
      return ["accountId": account, "calendarId": id]
    }
    let window: [String: Any] = [
      "startMilliseconds": milliseconds(start),
      "endMilliseconds": milliseconds(end),
    ]
    let empty = try await read(bridge, window: window, keys: [])
    XCTAssertTrue(empty.isEmpty)
    let firstRows = try await read(bridge, window: window, keys: [keys[0]])
    let secondRows = try await read(bridge, window: window, keys: [keys[1]])
    let both = try await read(bridge, window: window, keys: keys)
    XCTAssertEqual(firstRows.count, supportsFree ? 5 : 4)
    XCTAssertEqual(secondRows.count, 1)
    XCTAssertEqual(both.count, firstRows.count + secondRows.count)
    XCTAssertTrue(firstRows.allSatisfy { $0["calendarId"] as? String == calendarIDs[0] })
    XCTAssertTrue(secondRows.allSatisfy { $0["calendarId"] as? String == calendarIDs[1] })
    XCTAssertEqual(secondRows.first?["title"] as? String, label + " another calendar")
    XCTAssertFalse(both.contains { ($0["title"] as? String)?.contains("at start") == true
      || ($0["title"] as? String)?.contains("at end") == true })

    let timed = try XCTUnwrap(firstRows.first { $0["title"] as? String == label + " timed" })
    XCTAssertEqual(timed["recurring"] as? Bool, false)
    XCTAssertNil(timed["recurrenceId"])
    let allDay = try XCTUnwrap(firstRows.first { $0["title"] as? String == label + " all-day" })
    XCTAssertEqual(allDay["allDay"] as? Bool, true)
    XCTAssertEqual(allDay["startDate"] as? String, "2026-12-02")
    XCTAssertEqual(allDay["endDate"] as? String, "2026-12-03")
    let weekly = firstRows.filter { $0["title"] as? String == label + " weekly" }
    XCTAssertEqual(weekly.count, 2)
    XCTAssertTrue(weekly.allSatisfy { $0["recurring"] as? Bool == true })
    XCTAssertEqual(Set(weekly.compactMap { $0["recurrenceId"] as? String }).count, 2)

    for row in both {
      let title = try XCTUnwrap(row["title"] as? String)
      let native = try XCTUnwrap(before.first { item in
        item.title == title && item.calendar == (row["calendarId"] as? String) &&
          (item.allDay || milliseconds(item.start) == (row["startMilliseconds"] as? NSNumber)?.int64Value)
      })
      XCTAssertEqual((row["availability"] as? NSNumber)?.intValue, native.availability)
      if !native.allDay {
        XCTAssertEqual((row["endMilliseconds"] as? NSNumber)?.int64Value, milliseconds(native.end))
      }
    }
    if supportsFree {
      let free = try XCTUnwrap(firstRows.first { $0["title"] as? String == label + " free" })
      XCTAssertEqual((free["availability"] as? NSNumber)?.intValue, EKEventAvailability.free.rawValue)
    }

    store.reset()
    let after = try readFixture(store, calendarIDs, from: marginStart, to: marginEnd)
    XCTAssertEqual(after, before)
    XCTAssertEqual(store.calendar(withIdentifier: calendarIDs[0])?.title, "\(label) A")
    XCTAssertEqual(store.calendar(withIdentifier: calendarIDs[1])?.title, "\(label) B")
    let destination = try XCTUnwrap(rows.first { $0["calendarId"] as? String == calendarIDs[0] })
    try await verifyReviewedWrites(
      bridge, store: store, destination: destination, ids: calendarIDs,
      label: label, day: start, from: marginStart, to: marginEnd, original: before
    )
    try report([
      "permission": "full",
      "localCalendars": keys.count,
      "firstCalendarRows": firstRows.count,
      "secondCalendarRows": secondRows.count,
      "recurringOccurrences": weekly.count,
      "freeAvailabilitySupported": supportsFree,
      "fixtureUnchanged": after == before,
      "configuredCalendarAccounts": 0,
      "reviewedCreateVerified": true,
      "reviewedUpdateVerified": true,
      "writeReplayVerified": true,
      "otherFixtureEventsUnchanged": true,
    ])
  }

  @MainActor
  private func verifyReviewedWrites(
    _ bridge: EventKitCalendarBridge, store: EKEventStore, destination: [String: Any],
    ids: [String], label: String, day: Date, from: Date, to: Date,
    original: [FixtureEvent]
  ) async throws {
    let calendarID = try XCTUnwrap(destination["calendarId"] as? String)
    let accountID = try XCTUnwrap(destination["accountId"] as? String)
    guard let calendar = store.calendar(withIdentifier: calendarID),
          ids.contains(calendarID), calendar.title == "\(label) A",
          calendar.source?.sourceType == .local,
          calendar.source?.sourceIdentifier == accountID else {
      XCTFail("The reviewed write destination is outside the disposable local fixture.")
      return
    }

    let title = "\(label) reviewed copy"
    let updatedTitle = "\(label) reviewed update"
    let location = "Fixture studio"
    let updatedLocation = "Fixture annex"
    let notes = "Preserve this synthetic note through the scoped update."
    let copyStart = day + 10_800
    let copyEnd = copyStart + 1_800
    let updateStart = day + 14_400
    let updateEnd = updateStart + 2_700
    func draft(_ title: String, _ start: Date, _ end: Date) -> [String: Any] {
      ["title": title, "allDay": false, "wallTime": false,
       "startMilliseconds": milliseconds(start), "endMilliseconds": milliseconds(end)]
    }
    @MainActor
    func fields(_ method: String, _ arguments: [String: Any]) async throws -> [String: Any] {
      let response = try await invoke(bridge, method, arguments: arguments)
      return try XCTUnwrap(response as? [String: Any])
    }
    @MainActor
    func reject(_ method: String, _ arguments: [String: Any], _ code: String) async throws {
      do {
        _ = try await invoke(bridge, method, arguments: arguments)
        XCTFail("\(method) accepted an invalid review.")
      } catch {
        XCTAssertEqual(error.localizedDescription, code)
      }
    }

    var createDraft = draft(title, copyStart, copyEnd)
    createDraft["location"] = location
    createDraft["notes"] = notes
    let createReview = try await fields("prepareCreate", [
      "destination": destination, "draft": createDraft,
    ])
    XCTAssertEqual(createReview["calendarId"] as? String, calendarID)
    let createToken = try XCTUnwrap(createReview["reviewToken"] as? String)
    try await reject("createReviewedEvent", ["reviewToken": createToken, "confirmed": false],
                     "calendar_review_required")
    XCTAssertEqual(try readFixture(store, ids, from: from, to: to), original)
    let createArguments: [String: Any] = ["reviewToken": createToken, "confirmed": true]
    let created = try await fields("createReviewedEvent", createArguments)
    let eventID = try XCTUnwrap(created["eventId"] as? String)
    XCTAssertEqual(created["calendarId"] as? String, calendarID)
    XCTAssertEqual(created["accountId"] as? String, accountID)

    store.reset()
    let diagnostics = try await diagnoseCreatedEvent(
      bridge, store: store, accountID: accountID, calendarID: calendarID, eventID: eventID,
      expectedTitle: title, expectedStart: copyStart, expectedEnd: copyEnd,
      hasRevision: created["revision"] is String
    )
    let diagnosticText = try JSONSerialization.data(withJSONObject: diagnostics, options: [.sortedKeys])
    print("EASY_EVENTKIT_CREATED_DIAGNOSTICS \(String(decoding: diagnosticText, as: UTF8.self))")
    try report(["writeDiagnostics": diagnostics, "stage": "principal reviewed create returned"])
    XCTAssertEqual(diagnostics["bridgeMatches"] as? Int, 1)
    XCTAssertEqual(diagnostics["bridgeEventIdMatches"] as? Bool, true)
    XCTAssertEqual(diagnostics["bridgeMarkedRecurring"] as? Bool, false)
    XCTAssertEqual(diagnostics["bridgeHasRecurrenceId"] as? Bool, false)
    let copyEvents = try readFixture(store, ids, from: from, to: to)
    XCTAssertEqual(copyEvents.count, original.count + 1)
    let copy = try XCTUnwrap(copyEvents.first { $0.event == eventID })
    XCTAssertEqual(copy.calendar, calendarID)
    XCTAssertEqual(copy.title, title)
    XCTAssertEqual(copy.start, copyStart)
    XCTAssertEqual(copy.end, copyEnd)
    XCTAssertEqual(copy.location, location)
    XCTAssertEqual(copy.notes, notes)
    XCTAssertEqual(copyEvents.filter { $0.event != eventID }, original)

    let revision = try XCTUnwrap(created["revision"] as? String)
    let createReplay = try await fields("createReviewedEvent", createArguments)
    XCTAssertEqual(createReplay["eventId"] as? String, eventID)
    XCTAssertEqual(createReplay["revision"] as? String, revision)
    var updateDraft = draft(updatedTitle, updateStart, updateEnd)
    updateDraft["location"] = updatedLocation
    let updateArguments: [String: Any] = [
      "target": ["accountId": accountID, "calendarId": calendarID, "eventId": eventID],
      "expectedRevision": revision, "draft": updateDraft,
      "scope": ["location": true, "notes": false],
    ]
    let updateReview = try await fields("prepareUpdate", updateArguments)
    let updateToken = try XCTUnwrap(updateReview["reviewToken"] as? String)
    try await reject("updateReviewedEvent", ["reviewToken": updateToken, "confirmed": false],
                     "calendar_review_required")
    XCTAssertEqual(try readFixture(store, ids, from: from, to: to), copyEvents)
    let confirmUpdate: [String: Any] = ["reviewToken": updateToken, "confirmed": true]
    let updated = try await fields("updateReviewedEvent", confirmUpdate)
    XCTAssertEqual(updated["eventId"] as? String, eventID)
    XCTAssertEqual(updated["calendarId"] as? String, calendarID)
    let updatedRevision = try XCTUnwrap(updated["revision"] as? String)
    XCTAssertNotEqual(updatedRevision, revision)
    let updateReplay = try await fields("updateReviewedEvent", confirmUpdate)
    XCTAssertEqual(updateReplay["eventId"] as? String, eventID)
    XCTAssertEqual(updateReplay["revision"] as? String, updatedRevision)
    try await reject("prepareUpdate", updateArguments, "calendar_copy_changed")

    store.reset()
    let finalEvents = try readFixture(store, ids, from: from, to: to)
    XCTAssertEqual(finalEvents.count, original.count + 1)
    let saved = try XCTUnwrap(finalEvents.first { $0.event == eventID })
    XCTAssertEqual(saved.calendar, calendarID)
    XCTAssertEqual(saved.title, updatedTitle)
    XCTAssertEqual(saved.start, updateStart)
    XCTAssertEqual(saved.end, updateEnd)
    XCTAssertEqual(saved.location, updatedLocation)
    XCTAssertEqual(saved.notes, notes)
    XCTAssertEqual(finalEvents.filter { $0.event != eventID }, original)
  }

  @MainActor
  private func diagnoseCreatedEvent(
    _ bridge: EventKitCalendarBridge, store: EKEventStore, accountID: String,
    calendarID: String, eventID: String, expectedTitle: String,
    expectedStart: Date, expectedEnd: Date, hasRevision: Bool
  ) async throws -> [String: Any] {
    func eventEvidence(_ event: EKEvent?) -> [String: Any] {
      guard let event else { return ["visible": false] }
      return [
        "visible": true,
        "eventIdMatches": event.eventIdentifier == eventID,
        "calendarItemIdMatches": event.calendarItemIdentifier == eventID,
        "calendarIdMatches": event.calendar?.calendarIdentifier == calendarID,
        "localSourceMatches": event.calendar?.source?.sourceType == .local &&
          event.calendar?.source?.sourceIdentifier == accountID,
        "titleMatches": event.title == expectedTitle,
        "startMatches": event.startDate == expectedStart,
        "endMatches": event.endDate == expectedEnd,
        "hasRecurrenceRules": event.hasRecurrenceRules,
        "recurrenceRuleCount": event.recurrenceRules?.count ?? 0,
        "isDetached": event.isDetached,
        "hasOccurrenceDate": event.occurrenceDate != nil,
        "occurrenceDateMatchesStart": event.occurrenceDate == expectedStart,
        "hasLastModifiedDate": event.lastModifiedDate != nil,
      ]
    }

    func lookups(_ provider: EKEventStore) -> [String: Any] {
      let calendar = provider.calendar(withIdentifier: calendarID)
      let visible = calendar.map { selected in
        provider.events(matching: provider.predicateForEvents(
          withStart: expectedStart - 60, end: expectedEnd + 60, calendars: [selected]
        )).filter { $0.title == expectedTitle }
      } ?? []
      return [
        "byEventId": eventEvidence(provider.event(withIdentifier: eventID)),
        "byCalendarItemId": eventEvidence(provider.calendarItem(withIdentifier: eventID) as? EKEvent),
        "predicateMatches": visible.count,
        "predicateEvent": eventEvidence(visible.first),
      ]
    }

    let existing = lookups(store)
    let fresh = lookups(EKEventStore())
    let projection = try await read(bridge, window: [
      "startMilliseconds": milliseconds(expectedStart - 60),
      "endMilliseconds": milliseconds(expectedEnd + 60),
    ], keys: [["accountId": accountID, "calendarId": calendarID]])
      .filter { $0["title"] as? String == expectedTitle }
    return [
      "createReceiptHasRevision": hasRevision,
      "resetFixtureStore": existing,
      "freshStore": fresh,
      "bridgeMatches": projection.count,
      "bridgeEventIdMatches": projection.first?["eventId"] as? String == eventID,
      "bridgeMarkedRecurring": projection.first?["recurring"] as? Bool == true,
      "bridgeHasRecurrenceId": projection.first?["recurrenceId"] is String,
    ]
  }

  private func report(_ results: [String: Any]) throws {
    try JSONSerialization.data(withJSONObject: results).write(
      to: FileManager.default.temporaryDirectory.appendingPathComponent("easy-eventkit-smoke-result.json")
    )
  }

  private func makeCalendar(in store: EKEventStore, source: EKSource, title: String) throws -> EKCalendar {
    let calendar = EKCalendar(for: .event, eventStore: store)
    calendar.title = title
    calendar.source = source
    try store.saveCalendar(calendar, commit: true)
    return calendar
  }

  private func save(
    _ store: EKEventStore, _ calendar: EKCalendar, _ title: String,
    _ start: Date, _ end: Date, allDay: Bool = false, recurring: Bool = false,
    availability: EKEventAvailability? = nil
  ) throws {
    let event = EKEvent(eventStore: store)
    event.calendar = calendar
    event.title = title
    event.isAllDay = allDay
    event.startDate = start
    event.endDate = end
    if recurring {
      event.addRecurrenceRule(EKRecurrenceRule(
        recurrenceWith: .weekly, interval: 1, end: EKRecurrenceEnd(occurrenceCount: 2)
      ))
    }
    if let availability { event.availability = availability }
    try store.save(event, span: .thisEvent, commit: true)
  }

  @MainActor
  private func invoke(
    _ bridge: EventKitCalendarBridge, _ method: String, arguments: Any? = nil
  ) async throws -> Any {
    let result: Any? = await withCheckedContinuation { continuation in
      bridge.handle(FlutterMethodCall(methodName: method, arguments: arguments)) { value in
        continuation.resume(returning: value)
      }
    }
    if let error = result as? FlutterError {
      throw NSError(domain: "EasyEventKitReadFixture", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: error.code])
    }
    return try XCTUnwrap(result)
  }

  @MainActor
  private func read(
    _ bridge: EventKitCalendarBridge, window: [String: Any], keys: [[String: String]]
  ) async throws -> [[String: Any]] {
    var arguments = window
    arguments["calendars"] = keys
    let result = try await invoke(bridge, "events", arguments: arguments)
    return try XCTUnwrap(result as? [[String: Any]])
  }

  private struct FixtureEvent: Equatable {
    let calendar: String
    let event: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let availability: Int
    let timeZone: String?
    let location: String?
    let notes: String?
    let recurrenceDate: Date?
    let modificationDate: Date?
  }

  private func readFixture(
    _ store: EKEventStore, _ ids: [String], from: Date, to: Date
  ) throws -> [FixtureEvent] {
    let calendars = try ids.map { try XCTUnwrap(store.calendar(withIdentifier: $0)) }
    let predicate = store.predicateForEvents(withStart: from, end: to, calendars: calendars)
    return try store.events(matching: predicate).map { event in
      FixtureEvent(
        calendar: try XCTUnwrap(event.calendar?.calendarIdentifier),
        event: try XCTUnwrap(event.eventIdentifier),
        title: try XCTUnwrap(event.title),
        start: try XCTUnwrap(event.startDate),
        end: try XCTUnwrap(event.endDate),
        allDay: event.isAllDay,
        availability: event.availability.rawValue,
        timeZone: event.timeZone?.identifier,
        location: event.location,
        notes: event.notes,
        recurrenceDate: event.occurrenceDate,
        modificationDate: event.lastModifiedDate
      )
    }.sorted {
      if $0.start != $1.start { return $0.start < $1.start }
      return $0.title < $1.title
    }
  }

  private func milliseconds(_ date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1000).rounded())
  }
}
#endif
