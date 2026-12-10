//
//  Projection+TextFunctions.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation

// Text compared the way Foundation compares it: ignoring case or accents, or by the rules of the user's locale. SQLite only
// knows about ASCII case, so it calls back into Swift for each row it tests, and no index can help.

extension Projection where V == String {

    // MARK: Searching

    /// Whether the text contains `other`, ignoring case and accents by the rules of the current locale, like
    /// `String.localizedStandardContains(_:)`. This is the one for searches a person types.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.name.localizedStandardContains("jose") }   // finds José
    /// ```
    public func localizedStandardContains(_ other: String) -> Filter<T> { test(FilterOperand(other)) { $0.localizedStandardContains($1) } }
    public func localizedStandardContains<U>(_ other: Projection<U, String>) -> Filter<T> { test(other.operand) { $0.localizedStandardContains($1) } }

    /// Whether the text contains `other`, ignoring case by the rules of the current locale.
    public func localizedCaseInsensitiveContains(_ other: String) -> Filter<T> { test(FilterOperand(other)) { $0.localizedCaseInsensitiveContains($1) } }
    public func localizedCaseInsensitiveContains<U>(_ other: Projection<U, String>) -> Filter<T> { test(other.operand) { $0.localizedCaseInsensitiveContains($1) } }

    // MARK: Comparing

    /// How the text compares with `other`, ignoring case.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.email.caseInsensitiveCompare(address) == .orderedSame }
    /// ```
    public func caseInsensitiveCompare(_ other: String) -> Projection<T, ComparisonResult> { ordering(FilterOperand(other)) { $0.caseInsensitiveCompare($1) } }
    public func caseInsensitiveCompare<U>(_ other: Projection<U, String>) -> Projection<T, ComparisonResult> { ordering(other.operand) { $0.caseInsensitiveCompare($1) } }

    /// How the text compares with `other`, by the rules of the current locale.
    public func localizedCompare(_ other: String) -> Projection<T, ComparisonResult> { ordering(FilterOperand(other)) { $0.localizedCompare($1) } }
    public func localizedCompare<U>(_ other: Projection<U, String>) -> Projection<T, ComparisonResult> { ordering(other.operand) { $0.localizedCompare($1) } }

    /// How the text compares with `other`, ignoring case, by the rules of the current locale.
    public func localizedCaseInsensitiveCompare(_ other: String) -> Projection<T, ComparisonResult> { ordering(FilterOperand(other)) { $0.localizedCaseInsensitiveCompare($1) } }
    public func localizedCaseInsensitiveCompare<U>(_ other: Projection<U, String>) -> Projection<T, ComparisonResult> { ordering(other.operand) { $0.localizedCaseInsensitiveCompare($1) } }

    /// How the text compares with `other`, the way the Finder sorts names.
    public func localizedStandardCompare(_ other: String) -> Projection<T, ComparisonResult> { ordering(FilterOperand(other)) { $0.localizedStandardCompare($1) } }
    public func localizedStandardCompare<U>(_ other: Projection<U, String>) -> Projection<T, ComparisonResult> { ordering(other.operand) { $0.localizedStandardCompare($1) } }

    /// How the text compares with `other`, with any of the options `String.compare(_:options:range:locale:)` takes.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.city.compare("zurich", options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    /// ```
    public func compare(_ other: String, options: String.CompareOptions = [], locale: Locale? = nil) -> Projection<T, ComparisonResult> {
        ordering(FilterOperand(other)) { $0.compare($1, options: options, locale: locale) }
    }
    public func compare<U>(_ other: Projection<U, String>, options: String.CompareOptions = [], locale: Locale? = nil) -> Projection<T, ComparisonResult> {
        ordering(other.operand) { $0.compare($1, options: options, locale: locale) }
    }

    // MARK: Converting

    /// The text in lowercase, which can be compared or searched like the property itself.
    public func lowercased() -> Self { Projection(operand: .call(.lowercased, [operand])) }

    /// The text in uppercase, which can be compared or searched like the property itself.
    public func uppercased() -> Self { Projection(operand: .call(.uppercased, [operand])) }

    private func test(_ other: FilterOperand, _ body: @escaping @Sendable (String, String) -> Bool) -> Filter<T> {
        let function = FilterFunction(texts: { .integer(body($0, $1) ? 1 : 0) })
        return Filter(.compare(.call(function, [operand, other]), .equal, .value(.integer(1))))
    }

    private func ordering(_ other: FilterOperand, _ body: @escaping @Sendable (String, String) -> ComparisonResult) -> Projection<T, ComparisonResult> {
        // as an enum property would store it
        let function = FilterFunction(texts: { .integer(Int64(body($0, $1).rawValue)) })
        return Projection<T, ComparisonResult>(operand: .call(function, [operand, other]))
    }

}

extension FilterFunction {
    fileprivate static let lowercased = FilterFunction(text: { .text($0.lowercased()) })
    fileprivate static let uppercased = FilterFunction(text: { .text($0.uppercased()) })
}
