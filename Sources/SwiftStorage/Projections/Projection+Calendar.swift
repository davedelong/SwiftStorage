//
//  Projection+Calendar.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation

// `Calendar`'s questions about a date, asked of a date property:
//
//     try await store.fetch(Task.self) { Calendar.current.isDateInToday($0.due) }
//
// The calendar's time zone decides where each day starts and ends. A nil date isn't on any day.

extension Calendar {

    // MARK: Days and other periods
    //
    // These work out when the period starts and ends as the filter is built, and compare the property to that. So an index
    // can help, but a filter that's kept around doesn't notice when "today" becomes tomorrow.

    /// Matches values whose date is on the same day as `date`.
    public func isDate<T>(_ projection: Projection<T, Date>, inSameDayAs date: Date) -> Filter<T> { isDate(projection, equalTo: date, toGranularity: .day) }
    public func isDate<T>(_ projection: Projection<T, Date?>, inSameDayAs date: Date) -> Filter<T> { isDate(projection, equalTo: date, toGranularity: .day) }

    /// Matches values whose date is in the same hour, month, year, etc., as `date`.
    ///
    /// ```swift
    /// try await store.fetch(Task.self) { Calendar.current.isDate($0.due, equalTo: .now, toGranularity: .month) }
    /// ```
    public func isDate<T>(_ projection: Projection<T, Date>, equalTo date: Date, toGranularity component: Component) -> Filter<T> {
        guard let interval = dateInterval(of: component, for: date) else { return unsupported(projection.operand) }
        return projection.within(interval.start, (interval.end, .less))
    }
    public func isDate<T>(_ projection: Projection<T, Date?>, equalTo date: Date, toGranularity component: Component) -> Filter<T> {
        guard let interval = dateInterval(of: component, for: date) else { return unsupported(projection.operand) }
        return projection.within(interval.start, (interval.end, .less))
    }

    /// Matches values whose date is on the day the filter is built.
    public func isDateInToday<T>(_ projection: Projection<T, Date>) -> Filter<T> { isDate(projection, inSameDayAs: .now) }
    public func isDateInToday<T>(_ projection: Projection<T, Date?>) -> Filter<T> { isDate(projection, inSameDayAs: .now) }

    /// Matches values whose date is on the day before the filter is built.
    public func isDateInYesterday<T>(_ projection: Projection<T, Date>) -> Filter<T> { isDate(projection, inSameDayAs: day(-1)) }
    public func isDateInYesterday<T>(_ projection: Projection<T, Date?>) -> Filter<T> { isDate(projection, inSameDayAs: day(-1)) }

    /// Matches values whose date is on the day after the filter is built.
    public func isDateInTomorrow<T>(_ projection: Projection<T, Date>) -> Filter<T> { isDate(projection, inSameDayAs: day(1)) }
    public func isDateInTomorrow<T>(_ projection: Projection<T, Date?>) -> Filter<T> { isDate(projection, inSameDayAs: day(1)) }

    private func day(_ offset: Int) -> Date { date(byAdding: .day, value: offset, to: .now) ?? .now }

    /// A component with no beginning or end, like a time zone; compiling the filter throws.
    private func unsupported<T>(_ operand: FilterOperand) -> Filter<T> {
        Filter(.compare(operand, .equal, .unsupported(TypeDescriptor.for(Component.self))))
    }

    // MARK: Components
    //
    // SQLite doesn't know about calendars, so it calls back into Swift for each row it tests, and no index can help.

    /// One component of a date, such as its month, whatever the rest of the date is.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { Calendar.current.component(.month, from: $0.born) == 3 }
    /// ```
    public func component<T>(_ component: Component, from projection: Projection<T, Date>) -> Projection<T, Int> {
        Projection<T, Int>(operand: call(projection.operand) { .integer(Int64(self.component(component, from: $0))) })
    }
    public func component<T>(_ component: Component, from projection: Projection<T, Date?>) -> Projection<T, Int?> {
        Projection<T, Int?>(operand: call(projection.operand) { .integer(Int64(self.component(component, from: $0))) })
    }

    /// Matches values whose date is on a weekend.
    public func isDateInWeekend<T>(_ projection: Projection<T, Date>) -> Filter<T> { isDateInWeekend(projection.operand) }
    public func isDateInWeekend<T>(_ projection: Projection<T, Date?>) -> Filter<T> { isDateInWeekend(projection.operand) }

    private func isDateInWeekend<T>(_ operand: FilterOperand) -> Filter<T> {
        Filter(.compare(call(operand) { .integer(self.isDateInWeekend($0) ? 1 : 0) }, .equal, .value(.integer(1))))
    }

    private func call(_ operand: FilterOperand, _ body: @escaping @Sendable (Date) -> SQLiteValue) -> FilterOperand {
        let function = FilterFunction { arguments in
            guard let date = arguments.first?.decode(as: Date.self) as? Date else { return .null }
            return body(date)
        }
        return .call(function, [operand])
    }
}

extension DateInterval {
    /// Matches values whose date is in the interval, which includes both its start and its end.
    public func contains<T>(_ projection: Projection<T, Date>) -> Filter<T> { projection.within(start, (end, .lessOrEqual)) }
    public func contains<T>(_ projection: Projection<T, Date?>) -> Filter<T> { projection.within(start, (end, .lessOrEqual)) }
}
