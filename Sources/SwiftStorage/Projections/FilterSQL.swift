//
//  FilterSQL.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

extension Filter {

    /// A condition written in SQL, for what the other filters can't express.
    ///
    /// This is internal because the text isn't checked against the schema, and it runs as SQL wherever it came from.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.age > 18 && .sql("\($0.name) GLOB \(pattern)") }
    /// ```
    ///
    /// An interpolated property becomes its column, or whatever reads it. Everything else that's interpolated becomes a bound
    /// parameter, so it needs no quotes and can't be mistaken for SQL. The text has to be one complete expression;
    /// the fetch throws `StoreError.invalidSQL` if it isn't.
    ///
    /// Unlike in other filters, nil follows SQL's rules: comparing with it is neither true nor false, and negating that changes nothing.
    internal static func sql(_ sql: FilterSQL) -> Self {
        Filter(.sql(sql))
    }

}

/// The text of `Filter.sql(_:)`.
internal struct FilterSQL: Sendable, ExpressibleByStringInterpolation {

    internal enum Piece: Sendable {
        case text(String)
        case operand(FilterOperand)
        case list(Array<FilterOperand>)
        case filter(FilterNode)
    }

    internal var pieces: Array<Piece>

    init(stringLiteral value: String) {
        self.pieces = [.text(value)]
    }

    init(stringInterpolation: StringInterpolation) {
        self.pieces = stringInterpolation.pieces
    }

    struct StringInterpolation: StringInterpolationProtocol {

        fileprivate var pieces = Array<Piece>()

        init(literalCapacity: Int, interpolationCount: Int) { }

        mutating func appendLiteral(_ literal: String) { pieces.append(.text(literal)) }

        /// A property.
        mutating func appendInterpolation<T, V>(_ projection: Projection<T, V>) { pieces.append(.operand(projection.operand)) }

        /// Another filter, as a condition.
        mutating func appendInterpolation<T>(_ filter: Filter<T>) { pieces.append(.filter(filter.node)) }

        /// A value.
        mutating func appendInterpolation<V>(_ value: V) { pieces.append(.operand(FilterOperand(value))) }

        /// A list of values in parentheses, for `IN`.
        mutating func appendInterpolation<V>(_ values: Array<V>) { pieces.append(.list(values.map { FilterOperand($0) })) }
        mutating func appendInterpolation<V>(_ values: Set<V>) { pieces.append(.list(values.map { FilterOperand($0) })) }
    }

    /// Why the text can't be used, if it can't: things that would otherwise run, but not as whoever wrote it meant.
    internal var problem: String? {
        // what ends the quotes or comment the text is inside of
        var terminator: String? = nil
        for piece in pieces {
            guard case .text(let text) = piece else {
                if terminator != nil { return "interpolated values can't be inside of quotes or comments" }
                continue
            }
            var rest = text.unicodeScalars[...]
            func skip(_ string: String) -> Bool {
                guard rest.starts(with: string.unicodeScalars) else { return false }
                rest = rest.dropFirst(string.unicodeScalars.count)
                return true
            }
            while let next = rest.first {
                if let end = terminator {
                    // a doubled quote closes and reopens, which comes to the same thing
                    if skip(end) { terminator = nil } else { rest.removeFirst() }
                } else if skip("--") {
                    terminator = "\n"
                } else if skip("/*") {
                    terminator = "*/"
                } else {
                    switch next {
                        case "'", "\"", "`": terminator = String(next)
                        case "[": terminator = "]"
                        case "?", ":", "@", "$": return "parameters are interpolated, as in \\(value)"
                        default: break
                    }
                    rest.removeFirst()
                }
            }
        }
        return nil
    }
}
