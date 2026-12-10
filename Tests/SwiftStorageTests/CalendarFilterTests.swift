//
//  CalendarFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct FixEvent: Identifiable, Equatable {
    let id: Int
    var starts: Date
    var ends: Date?
}

struct CalendarFilterTests {

    private static func calendar(_ zone: String, _ identifier: Calendar.Identifier = .gregorian) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private static let calendars = [calendar("UTC"), calendar("America/Los_Angeles"), calendar("Asia/Kathmandu"), calendar("UTC", .hebrew)]

    // around midnight, month ends, the new year, a leap day, and the day the clocks change in the US
    private static let dates = ["2023-12-31T23:59:59Z", "2024-01-01T00:00:00Z", "2024-01-01T07:59:59Z", "2024-01-01T08:00:00Z", "2024-02-29T12:00:00Z",
                                "2024-03-10T07:59:59Z", "2024-03-10T08:00:00Z", "2024-03-10T10:30:00Z", "2024-03-11T06:59:59Z", "2024-03-11T07:00:00Z",
                                "2024-03-16T12:00:00Z", "2025-03-10T12:00:00Z", "1969-12-31T12:00:00Z"].map { try! Date($0, strategy: .iso8601) }

    private static let events = dates.enumerated().map { FixEvent(id: $0 + 1, starts: $1, ends: $0.isMultiple(of: 3) ? nil : $1) }

    /// Checks that `filter` and its negation fetch what `swift` picks out of the same events.
    @discardableResult
    private func check(_ filter: (Projection<FixEvent, FixEvent>) -> SwiftStorage.Filter<FixEvent>, swift: (FixEvent) -> Bool,
                       sourceLocation: SourceLocation = #_sourceLocation) async throws -> Int {
        let store = try await store()
        let built = filter(Projection())
        let found = try await store.fetch(FixEvent.self, matching: built)
        #expect(found.map(\.id) == Self.events.filter(swift).map(\.id), sourceLocation: sourceLocation)
        #expect(try await store.fetch(FixEvent.self, matching: !built).count == Self.events.count - found.count, sourceLocation: sourceLocation)
        return found.count
    }

    private func store(_ events: Array<FixEvent> = events) async throws -> Store {
        let store = try Store(schema: try Schema(FixEvent.self), location: .memory)
        for event in events { try await store.save(event) }
        return store
    }

    // MARK: - Generated SQL

    @Test
    func aDayIsARange() throws {
        let day = try Date("2024-01-01T12:00:00Z", strategy: .iso8601)
        let filter = Self.calendar("UTC").isDate(Projection<FixEvent, FixEvent>().starts, inSameDayAs: day)
        let compiled = try FilterCompiler.compile(filter, schema: try Schema(FixEvent.self))
        #expect(try compiled.condition.sql() == "Q_FixEvent.starts >= ?1 AND Q_FixEvent.starts < ?2")
        #expect(compiled.bindings == [.real(1_704_067_200), .real(1_704_153_600)])
    }

    @Test
    func aComponentCallsSwift() throws {
        let filter = Self.calendar("UTC").component(.month, from: Projection<FixEvent, FixEvent>().starts) == 3
        let compiled = try FilterCompiler.compile(filter, schema: try Schema(FixEvent.self))
        #expect(try compiled.condition.sql() == "swift_call ( ?1 , Q_FixEvent.starts ) IS ?2")
    }

    // MARK: - Periods

    @Test(arguments: calendars)
    func sameDay(_ calendar: Calendar) async throws {
        for date in Self.dates {
            let found = try await check({ calendar.isDate($0.starts, inSameDayAs: date) }, swift: { calendar.isDate($0.starts, inSameDayAs: date) })
            #expect(found >= 1)
            try await check({ calendar.isDate($0.ends, inSameDayAs: date) }, swift: { $0.ends.map { calendar.isDate($0, inSameDayAs: date) } ?? false })
        }
    }

    @Test(arguments: calendars, [Calendar.Component.year, .month, .day, .hour, .minute, .second, .weekOfYear])
    func granularity(_ calendar: Calendar, _ component: Calendar.Component) async throws {
        for date in Self.dates {
            let found = try await check({ calendar.isDate($0.starts, equalTo: date, toGranularity: component) },
                                        swift: { calendar.isDate($0.starts, equalTo: date, toGranularity: component) })
            #expect(found >= 1)
            try await check({ calendar.isDate($0.ends, equalTo: date, toGranularity: component) },
                            swift: { $0.ends.map { calendar.isDate($0, equalTo: date, toGranularity: component) } ?? false })
        }
    }

    @Test
    func theTimeZoneDecidesTheDay() async throws {
        let instant = try Date("2024-01-01T07:59:59Z", strategy: .iso8601)
        let store = try await store([FixEvent(id: 1, starts: instant)])
        let midnight = try Date("2024-01-01T00:00:00Z", strategy: .iso8601), newYear = try Date("2024-01-01T12:00:00Z", strategy: .iso8601)
        let utc = Self.calendar("UTC"), la = Self.calendar("America/Los_Angeles")
        #expect(try await store.fetch(FixEvent.self) { utc.isDate($0.starts, inSameDayAs: newYear) }.count == 1)
        #expect(try await store.fetch(FixEvent.self) { la.isDate($0.starts, inSameDayAs: newYear) }.count == 0)
        #expect(try await store.fetch(FixEvent.self) { la.isDate($0.starts, inSameDayAs: midnight) }.count == 1)
    }

    @Test
    func todayYesterdayAndTomorrow() async throws {
        let calendar = Self.calendar("America/Los_Angeles")
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
        let events = [-2, -1, 0, 1, 2].map { offset in
            let date = calendar.date(byAdding: .day, value: offset, to: noon)!
            return FixEvent(id: offset + 3, starts: date, ends: date)
        }
        let store = try await store(events + [FixEvent(id: 9, starts: .distantPast, ends: nil)])
        #expect(try await store.fetch(FixEvent.self) { calendar.isDateInYesterday($0.starts) }.map(\.id) == [2])
        #expect(try await store.fetch(FixEvent.self) { calendar.isDateInToday($0.starts) }.map(\.id) == [3])
        #expect(try await store.fetch(FixEvent.self) { calendar.isDateInTomorrow($0.starts) }.map(\.id) == [4])
        #expect(try await store.fetch(FixEvent.self) { calendar.isDateInYesterday($0.ends) }.map(\.id) == [2])
        #expect(try await store.fetch(FixEvent.self) { calendar.isDateInToday($0.ends) }.map(\.id) == [3])
        #expect(try await store.fetch(FixEvent.self) { calendar.isDateInTomorrow($0.ends) }.map(\.id) == [4])
        #expect(try await store.fetch(FixEvent.self) { !calendar.isDateInToday($0.ends) }.map(\.id) == [1, 2, 4, 5, 9])
    }

    @Test
    func componentsWithNoPeriodThrow() async throws {
        let store = try await store()
        await #expect(throws: StoreError.self) { try await store.fetch(FixEvent.self) { Calendar.current.isDate($0.starts, equalTo: .now, toGranularity: .timeZone) } }
        await #expect(throws: StoreError.self) { try await store.fetch(FixEvent.self) { Calendar.current.isDate($0.ends, equalTo: .now, toGranularity: .timeZone) } }
    }

    // MARK: - Components

    @Test(arguments: calendars, [Calendar.Component.era, .year, .month, .day, .hour, .minute, .second, .weekday, .weekOfYear])
    func components(_ calendar: Calendar, _ component: Calendar.Component) async throws {
        for date in Self.dates {
            let value = calendar.component(component, from: date)
            let found = try await check({ calendar.component(component, from: $0.starts) == value }, swift: { calendar.component(component, from: $0.starts) == value })
            #expect(found >= 1)
            try await check({ calendar.component(component, from: $0.ends) == value }, swift: { $0.ends.map { calendar.component(component, from: $0) } == value })
        }
    }

    @Test
    func componentsAreNumbers() async throws {
        let utc = Self.calendar("UTC")
        #expect(try await check({ (1 ... 2).contains(utc.component(.month, from: $0.starts)) }, swift: { (1 ... 2).contains(utc.component(.month, from: $0.starts)) }) == 4)
        #expect(try await check({ utc.component(.year, from: $0.starts) % 4 == 0 }, swift: { utc.component(.year, from: $0.starts) % 4 == 0 }) == 10)
        #expect(try await check({ utc.component(.day, from: $0.starts) > utc.component(.hour, from: $0.starts) },
                                swift: { utc.component(.day, from: $0.starts) > utc.component(.hour, from: $0.starts) }) > 0)
        #expect(try await check({ utc.component(.month, from: $0.ends) == nil }, swift: { $0.ends == nil }) == 5)
    }

    @Test(arguments: calendars)
    func weekends(_ calendar: Calendar) async throws {
        #expect(try await check({ calendar.isDateInWeekend($0.starts) }, swift: { calendar.isDateInWeekend($0.starts) }) > 0)
        try await check({ calendar.isDateInWeekend($0.ends) }, swift: { $0.ends.map { calendar.isDateInWeekend($0) } ?? false })
    }

    // MARK: - Intervals

    @Test
    func dateIntervalsIncludeBothEnds() async throws {
        let interval = DateInterval(start: Self.dates[1], end: Self.dates[4])
        #expect(try await check({ interval.contains($0.starts) }, swift: { interval.contains($0.starts) }) == 4)
        #expect(try await check({ interval.contains($0.ends) }, swift: { $0.ends.map(interval.contains) ?? false }) == 3)
    }

    // MARK: - Elsewhere in a filter

    @Test
    func throughRelationshipsAndElements() async throws {
        let utc = Self.calendar("UTC"), epoch = Date(timeIntervalSince1970: 0)
        #expect(try await Fix.check({ utc.component(.year, from: $0.born) == 1970 && $0.address.city == "Portland" },
                                    swift: { utc.component(.year, from: $0.born) == 1970 && $0.address.city == "Portland" }) == ["Ann", "ben"])
        #expect(try await Fix.check({ $0.friends.contains { utc.isDate($0.born, equalTo: epoch, toGranularity: .year) } },
                                    swift: { $0.friends.contains { utc.isDate($0.born, equalTo: epoch, toGranularity: .year) } }) == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ utc.component(.year, from: $0.died ?? $0.born) == 1969 }, swift: { utc.component(.year, from: $0.died ?? $0.born) == 1969 }) == ["José"])
    }
}
