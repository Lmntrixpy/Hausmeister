import Foundation
import Testing
@testable import HACore

@Suite("Editing calendars, to-do lists and speaker groups")
struct EditingTests {
    private let berlin = TimeZone(identifier: "Europe/Berlin")!

    private func date(_ text: String) -> Date { HADate.parse(text)! }

    // MARK: Calendar

    @Test func eventTimesAreTheServersLocalTime() {
        var draft = HACalendarEventDraft(calendar: "calendar.a")
        draft.summary = " Dentist "
        draft.start = date("2027-01-05T17:00:00Z")
        draft.end = date("2027-01-05T18:30:00Z")
        #expect(draft.payload(timeZone: berlin, updating: false)
            == ["summary": "Dentist", "dtstart": "2027-01-05T18:00:00", "dtend": "2027-01-05T19:30:00"])
        // An update also clears texts.
        #expect(draft.payload(timeZone: berlin, updating: true)["location"] == "")
        draft.end = draft.start
        #expect(!draft.isValid)
    }

    @Test func allDayEventsEndTheDayAfter() throws {
        let event = try #require(HACalendarEvent(json: ["summary": "Trip", "uid": "1", "start": ["date": "2027-01-05"], "end": ["date": "2027-01-08"]], calendar: "calendar.a"))
        let draft = HACalendarEventDraft(event)
        #expect(HADay.text(draft.end) == "2027-01-07")
        let payload = draft.payload(timeZone: berlin, updating: true)
        #expect(payload["dtstart"] == "2027-01-05" && payload["dtend"] == "2027-01-08")
    }

    @Test func movingTheStartKeepsTheDuration() {
        var draft = HACalendarEventDraft(calendar: "calendar.a")
        draft.moveStart(to: date("2027-02-01T10:00:00Z"))
        #expect(draft.end == date("2027-02-01T11:00:00Z"))
    }

    @Test func recurrenceRules() throws {
        let start = date("2027-01-05T17:00:00Z")
        for text in ["FREQ=DAILY", "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH", "FREQ=MONTHLY;COUNT=5", "FREQ=YEARLY;UNTIL=20300105T180000"] {
            let rule = try #require(HARecurrenceRule(text, timeZone: berlin))
            #expect(rule.text(start: start, isAllDay: false, timeZone: berlin) == text)
        }
        let allDay = try #require(HARecurrenceRule("FREQ=DAILY;UNTIL=20270110", timeZone: berlin))
        #expect(allDay.text(start: start, isAllDay: true, timeZone: berlin) == "FREQ=DAILY;UNTIL=20270110")
        for text in ["FREQ=MONTHLY;BYDAY=2TU", "FREQ=WEEKLY;BYSETPOS=1", "FREQ=HOURLY", "INTERVAL=2", "FREQ=MONTHLY;BYMONTHDAY=3"] {
            #expect(HARecurrenceRule(text) == nil, "\(text)")
        }
    }

    @Test func seriesKeepRulesTheEditorCannotShow() throws {
        func event(_ rule: String) throws -> HACalendarEvent {
            try #require(HACalendarEvent(json: ["summary": "A", "uid": "1", "recurrence_id": "20270105T180000", "rrule": .string(rule),
                                                "start": ["dateTime": "2027-01-05T18:00:00+01:00"], "end": ["dateTime": "2027-01-05T19:00:00+01:00"]], calendar: "calendar.a"))
        }
        let custom = HACalendarEventDraft(try event("FREQ=MONTHLY;BYDAY=1TU"), timeZone: berlin)
        #expect(custom.payload(timeZone: berlin, updating: true)["rrule"] == "FREQ=MONTHLY;BYDAY=1TU")
        // A single event of a series has no rule.
        #expect(custom.payload(timeZone: berlin, updating: true, withRule: false)["rrule"] == nil)
        // 5 January 2027 is a Tuesday: the rule follows the start.
        #expect(HACalendarEventDraft(try event("FREQ=WEEKLY;BYDAY=TU"), timeZone: berlin).recurrence?.weekdays == [])
        #expect(HACalendarEventDraft(try event("FREQ=WEEKLY;BYDAY=TU,WE"), timeZone: berlin).recurrence?.weekdays == [3, 4])

        let command = try event("FREQ=DAILY").reference("calendar/event/delete", range: .thisAndFuture)
        #expect(command["recurrence_id"] == "20270105T180000" && command["recurrence_range"] == "THISANDFUTURE")
    }

    // MARK: To-do lists

    @Test func savesOnlyWhatChangedAndTheListSupports() throws {
        let item = HATodoItem(uid: "1", summary: "Milk", isCompleted: false, due: "2027-01-05", description: "2 l")
        let all = HATodoFeatures(rawValue: 127)
        var draft = HATodoDraft(item)
        #expect(draft.updateCall(item, list: "todo.a", features: all) == nil)
        draft.summary = "Oat milk"
        #expect(draft.updateCall(item, list: "todo.a", features: all)?.data == ["item": "1", "rename": "Oat milk"])
        draft = HATodoDraft(item)
        draft.due = nil
        draft.description = ""
        #expect(draft.updateCall(item, list: "todo.a", features: all)?.data == ["item": "1", "due_date": .null, "description": .null])
        #expect(draft.updateCall(item, list: "todo.a", features: [.update, .dueDateTime])?.data == ["item": "1", "due_datetime": .null])
        #expect(draft.updateCall(item, list: "todo.a", features: [.update]) == nil)

        let timed = HATodoDraft(summary: "Call", due: HATodoDue(date: date("2027-01-05T17:00:00Z"), hasTime: true))
        #expect(timed.addCall(list: "todo.a", features: all).data["due_datetime"]?.stringValue.flatMap(HADate.parse) == date("2027-01-05T17:00:00Z"))
        #expect(timed.addCall(list: "todo.a", features: [.create, .dueDate]).data["due_date"] != nil)
        #expect(timed.addCall(list: "todo.a", features: .create).data == ["item": "Call"])
    }

    @Test func overdue() throws {
        let now = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 5, hour: 12))!
        #expect(try !#require(HATodoDue("2027-01-05")).isOverdue(now: now))
        #expect(try #require(HATodoDue("2027-01-04")).isOverdue(now: now))
        #expect(HATodoDue("soon") == nil)
    }

    // MARK: Speakers

    @Test func speakerGroups() {
        #expect(HASpeakerGroup.calls(for: "media_player.a", current: ["media_player.b"], selected: ["media_player.b"]).isEmpty)
        let calls = HASpeakerGroup.calls(for: "media_player.a", current: ["media_player.b"], selected: ["media_player.c"])
        #expect(calls.map(\.service) == ["join", "unjoin"])
        #expect(calls[0].target["entity_id"] == "media_player.a" && calls[0].data["group_members"] == ["media_player.c"])
        #expect(calls[1].target["entity_id"] == "media_player.b")
    }

    // MARK: Demo

    private func server() -> DemoServer { DemoServer(storage: nil, language: .en) }

    private func events(_ server: DemoServer, _ start: Date, _ end: Date) async throws -> [HACalendarEvent] {
        var url = URLComponents(string: "http://demo.hausmeister.invalid/api/calendars/calendar.family")!
        url.queryItems = [URLQueryItem(name: "start", value: HADate.format(start)), URLQueryItem(name: "end", value: HADate.format(end))]
        let (data, _) = await server.respond(to: URLRequest(url: url.url!))
        return (try JSONValue.parse(data).arrayValue ?? []).compactMap { HACalendarEvent(json: $0, calendar: "calendar.family") }.sorted { $0.start < $1.start }
    }

    @Test func demoCalendarEditsSeries() async throws {
        let server = server()
        let start = Calendar.current.startOfDay(for: Date()), end = start.addingTimeInterval(28 * 86400)
        let before = try await events(server, start, end)
        #expect(before.count >= 27)
        let sports = before.filter { $0.summary == "Sports" }
        #expect(sports.count >= 3 && sports.allSatisfy(\.isRecurring))

        // One event only.
        var draft = HACalendarEventDraft(sports[1])
        draft.summary = "Swimming"
        var command = sports[1].reference("calendar/event/update", range: .thisEvent)
        command["event"] = draft.payload(timeZone: .current, updating: true, withRule: false)
        _ = try await server.command("calendar/event/update", .object(command))
        var now = try await events(server, start, end)
        #expect(now.filter { $0.summary == "Swimming" }.map(\.start) == [sports[1].start])
        #expect(now.count { $0.summary == "Sports" } == sports.count - 1)

        // This and all following.
        _ = try await server.command("calendar/event/delete", .object(sports[1].reference("calendar/event/delete", range: .thisAndFuture)))
        now = try await events(server, start, end)
        #expect(now.filter { $0.summary == "Sports" }.map(\.start) == [sports[0].start])

        var new = HACalendarEventDraft(calendar: "calendar.family")
        new.summary = "Course"
        new.recurrence = HARecurrenceRule(frequency: .weekly, weekdays: [2, 5], end: .after(3))
        _ = try await server.command("calendar/event/create", ["event": new.payload(timeZone: .current, updating: false)])
        #expect(try await events(server, start, end).count { $0.summary == "Course" } == 3)
    }

    @Test func demoTodoListKeepsDetailsAndOrder() async throws {
        let server = server()
        func items() async throws -> [HATodoItem] { HATodoItem.parse(try await server.command("todo/item/list", ["entity_id": "todo.shopping_list"])) }
        let first = try await items()
        try await server.callService("todo", "update_item", data: ["entity_id": "todo.shopping_list", "item": .string(first[0].uid),
                                                                    "due_date": "2027-01-05", "description": "fresh"], live: false)
        #expect(try await items()[0].due == "2027-01-05")
        #expect(try await items()[0].description == "fresh")
        _ = try await server.command("todo/item/move", ["entity_id": "todo.shopping_list", "uid": .string(first[0].uid), "previous_uid": .string(first[1].uid)])
        #expect(try await items().prefix(2).map(\.uid) == [first[1].uid, first[0].uid])
        _ = try await server.command("todo/item/move", ["entity_id": "todo.shopping_list", "uid": .string(first[0].uid)])
        #expect(try await items().map(\.uid) == first.map(\.uid))
    }

    @Test func demoMediaAndGroups() async throws {
        let server = server()
        func state(_ id: String) async throws -> HAEntityState? {
            (try await server.command("get_states", [:]).arrayValue ?? []).compactMap(HAEntityState.init(json:)).first { $0.entityID == id }
        }
        let root = try #require(HAMediaItem(try await server.command("media_player/browse_media", [:])))
        let album = try #require(root.children.first)
        #expect(album.canExpand && album.canPlay && album.children.isEmpty)
        let folder = try #require(HAMediaItem(try await server.command("media_player/browse_media", ["media_content_id": .string(album.contentID)])))
        let song = try #require(folder.children.last)
        try await server.callService("media_player", "play_media", data: song.playCall(on: "media_player.kitchen").data.merging(["entity_id": "media_player.kitchen"]) { a, _ in a }, live: false)
        #expect(try await state("media_player.kitchen")?.attributes["media_title"]?.stringValue == song.title)

        try await server.callService("media_player", "join", data: ["entity_id": "media_player.living_room", "group_members": ["media_player.kitchen"]], live: false)
        #expect(HASpeakerGroup.members(of: try await state("media_player.living_room")) == ["media_player.kitchen"])
        #expect(HASpeakerGroup.members(of: try await state("media_player.kitchen")) == ["media_player.living_room"])
        try await server.callService("media_player", "unjoin", data: ["entity_id": "media_player.kitchen"], live: false)
        #expect(HASpeakerGroup.members(of: try await state("media_player.living_room")).isEmpty)
        #expect(HASpeakerGroup.members(of: try await state("media_player.kitchen")).isEmpty)
    }

    @Test func demoScriptUsesItsInput() async throws {
        let server = server()
        let fields = try #require(HAScriptField.scripts(in: try await server.command("get_services", [:]))["set_lights"])
        #expect(fields.first?.key == "lights")
        try await server.callService("script", "turn_on", data: ["entity_id": "script.set_lights", "variables": ["lights": ["light.desk"], "brightness": 40]], live: false)
        let states = (try await server.command("get_states", [:]).arrayValue ?? []).compactMap(HAEntityState.init(json:))
        #expect(states.first { $0.entityID == "light.desk" }?.attributes["brightness"] == 102)
    }
}
