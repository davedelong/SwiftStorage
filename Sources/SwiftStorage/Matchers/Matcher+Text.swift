//
//  Matcher+Text.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation

// Types stored as TEXT.

// MARK: - Character

extension Matcher where V == Character {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func < (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func < (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func < (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func <= (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func <= (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func <= (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func > (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func > (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func > (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func >= (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
    public static func >= (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
    public static func >= (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
}

extension Sequence where Element == Character {
    public func contains<T>(_ matcher: Matcher<T, Character>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Character?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Character? {
    public func contains<T>(_ matcher: Matcher<T, Character?>) -> Filter<T> { member(matcher) }
}

// MARK: - String

extension Matcher where V == String {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func < (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func < (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func < (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func <= (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func <= (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func <= (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func > (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func > (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func > (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func >= (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
    public static func >= (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
    public static func >= (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }

    /// Case-sensitive, like `String.contains(_:)`.
    public func contains(_ other: String) -> Filter<T> { Filter(.compare(.init(self), .contains, .init(other))) }
    public func hasPrefix(_ prefix: String) -> Filter<T> { Filter(.compare(.init(self), .hasPrefix, .init(prefix))) }
    public func hasSuffix(_ suffix: String) -> Filter<T> { Filter(.compare(.init(self), .hasSuffix, .init(suffix))) }

    // the same, against another property, of the same value or an enclosing one

    /// Whether the text contains another property's, as in `$0.email.contains($0.username)`.
    public func contains<U>(_ other: Matcher<U, String>) -> Filter<T> { Filter(.compare(.init(self), .contains, .init(other))) }
    public func hasPrefix<U>(_ prefix: Matcher<U, String>) -> Filter<T> { Filter(.compare(.init(self), .hasPrefix, .init(prefix))) }
    public func hasSuffix<U>(_ suffix: Matcher<U, String>) -> Filter<T> { Filter(.compare(.init(self), .hasSuffix, .init(suffix))) }

    // Regexes match as they do on a String. SQLite calls back into Swift for each row it tests, so no index can help.

    /// Whether the regex matches anywhere in the text, like `String.contains(_:)`.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.name.contains(/D[aeiou]+/) }
    /// ```
    ///
    /// Any closures in the regex run on the store's actor, so they mustn't depend on state that isn't safe to share.
    /// If one throws, so does the fetch.
    public func contains(_ regex: some RegexComponent) -> Filter<T> { matches(regex, .anywhere) }

    /// Whether the text starts with a match of the regex, like `String.starts(with:)`.
    ///
    /// Closures in the regex are run as they are for `contains(_:)`.
    public func starts(with regex: some RegexComponent) -> Filter<T> { matches(regex, .prefix) }

    /// Whether the regex matches all of the text, as when `String.wholeMatch(of:)` isn't nil.
    ///
    /// Closures in the regex are run as they are for `contains(_:)`.
    public func wholeMatch(of regex: some RegexComponent) -> Filter<T> { matches(regex, .whole) }

    private func matches(_ regex: some RegexComponent, _ match: FilterRegex.Match) -> Filter<T> {
        Filter(.matches(operand, FilterRegex(regex, match: match)))
    }
}

extension Sequence where Element == String {
    public func contains<T>(_ matcher: Matcher<T, String>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, String?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == String? {
    public func contains<T>(_ matcher: Matcher<T, String?>) -> Filter<T> { member(matcher) }
}

// MARK: - UUID

extension Matcher where V == UUID {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func < (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func < (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func < (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func <= (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func <= (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func <= (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func > (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func > (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func > (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func >= (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
    public static func >= (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
    public static func >= (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
}

extension Sequence where Element == UUID {
    public func contains<T>(_ matcher: Matcher<T, UUID>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, UUID?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UUID? {
    public func contains<T>(_ matcher: Matcher<T, UUID?>) -> Filter<T> { member(matcher) }
}

// MARK: - URL

extension Matcher where V == URL {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
}

extension Sequence where Element == URL {
    public func contains<T>(_ matcher: Matcher<T, URL>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, URL?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == URL? {
    public func contains<T>(_ matcher: Matcher<T, URL?>) -> Filter<T> { member(matcher) }
}

// MARK: - Decimal

extension Matcher where V == Decimal {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func < (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func < (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func < (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func <= (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func <= (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func <= (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func > (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func > (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func > (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func >= (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
    public static func >= (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
    public static func >= (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
}

extension Sequence where Element == Decimal {
    public func contains<T>(_ matcher: Matcher<T, Decimal>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Decimal?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Decimal? {
    public func contains<T>(_ matcher: Matcher<T, Decimal?>) -> Filter<T> { member(matcher) }
}
