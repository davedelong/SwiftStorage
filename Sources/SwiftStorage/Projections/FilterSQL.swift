//
//  FilterSQL.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import SQLiteSyntax

extension Filter {

    /// A condition built with SQLiteSyntax, for what the other filters can't express.
    ///
    /// This is internal because the expression isn't checked against the schema.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.age > 18 && .sql($0.name, pattern) { .glob($0, negated: false, glob: $1) } }
    /// ```
    ///
    /// `build` is given each argument as an expression: a property becomes its column, or whatever reads it; a filter becomes
    /// its condition; an array or set becomes an `expressionList` of parameters (see `Expression.isIn(_:negated:)`); and
    /// anything else becomes a bound parameter. `build` shouldn't add parameters of its own, since they're numbered for it.
    ///
    /// Unlike in other filters, nil follows SQL's rules: comparing with it is neither true nor false, and negating that changes nothing.
    internal static func sql(_ build: @escaping @Sendable () -> SQLiteSyntax.Expression) -> Self {
        Filter(.sql(FilterSQL([]) { _ in build() }))
    }

    internal static func sql<A>(_ a: A, _ build: @escaping @Sendable (SQLiteSyntax.Expression) -> SQLiteSyntax.Expression) -> Self {
        Filter(.sql(FilterSQL([.init(a)]) { build($0[0]) }))
    }

    internal static func sql<A, B>(_ a: A, _ b: B,
                                   _ build: @escaping @Sendable (SQLiteSyntax.Expression, SQLiteSyntax.Expression) -> SQLiteSyntax.Expression) -> Self {
        Filter(.sql(FilterSQL([.init(a), .init(b)]) { build($0[0], $0[1]) }))
    }

    internal static func sql<A, B, C>(_ a: A, _ b: B, _ c: C,
                                      _ build: @escaping @Sendable (SQLiteSyntax.Expression, SQLiteSyntax.Expression,
                                                                    SQLiteSyntax.Expression) -> SQLiteSyntax.Expression) -> Self {
        Filter(.sql(FilterSQL([.init(a), .init(b), .init(c)]) { build($0[0], $0[1], $0[2]) }))
    }

    internal static func sql<A, B, C, D>(_ a: A, _ b: B, _ c: C, _ d: D,
                                         _ build: @escaping @Sendable (SQLiteSyntax.Expression, SQLiteSyntax.Expression,
                                                                       SQLiteSyntax.Expression, SQLiteSyntax.Expression) -> SQLiteSyntax.Expression) -> Self {
        Filter(.sql(FilterSQL([.init(a), .init(b), .init(c), .init(d)]) { build($0[0], $0[1], $0[2], $0[3]) }))
    }

    internal static func sql<A, B, C, D, E>(_ a: A, _ b: B, _ c: C, _ d: D, _ e: E,
                                            _ build: @escaping @Sendable (SQLiteSyntax.Expression, SQLiteSyntax.Expression, SQLiteSyntax.Expression,
                                                                          SQLiteSyntax.Expression, SQLiteSyntax.Expression) -> SQLiteSyntax.Expression) -> Self {
        Filter(.sql(FilterSQL([.init(a), .init(b), .init(c), .init(d), .init(e)]) { build($0[0], $0[1], $0[2], $0[3], $0[4]) }))
    }
}

/// The arguments of `Filter.sql`, and how to make its condition from them once they're compiled.
internal struct FilterSQL: Sendable {

    internal enum Argument: Sendable {
        case operand(FilterOperand)
        case list(Array<FilterOperand>)
        case filter(FilterNode)

        init<A>(_ value: A) {
            // by its static type, so that, say, a nil String is encoded as one
            if let source = value as? any FilterSQLArgumentSource {
                self = source.sqlArgument
            } else {
                self = .operand(FilterOperand(value))
            }
        }
    }

    internal let arguments: Array<Argument>
    /// Called with an expression for each argument, in order.
    internal let build: @Sendable (Array<SQLiteSyntax.Expression>) -> SQLiteSyntax.Expression

    init(_ arguments: Array<Argument>, _ build: @escaping @Sendable (Array<SQLiteSyntax.Expression>) -> SQLiteSyntax.Expression) {
        self.arguments = arguments
        self.build = build
    }
}

/// What isn't just a value when it's an argument of `Filter.sql`.
internal protocol FilterSQLArgumentSource {
    var sqlArgument: FilterSQL.Argument { get }
}

extension Projection: FilterSQLArgumentSource {
    var sqlArgument: FilterSQL.Argument { .operand(operand) }
}

extension Filter: FilterSQLArgumentSource {
    var sqlArgument: FilterSQL.Argument { .filter(node) }
}

extension Array: FilterSQLArgumentSource {
    var sqlArgument: FilterSQL.Argument { .list(map { FilterOperand($0) }) }
}

extension Set: FilterSQLArgumentSource {
    var sqlArgument: FilterSQL.Argument { .list(map { FilterOperand($0) }) }
}

extension SQLiteSyntax.Expression {

    /// Whether this is one of the elements of a list that `Filter.sql` was given.
    internal func isIn(_ list: SQLiteSyntax.Expression, negated: Bool = false) -> SQLiteSyntax.Expression {
        guard case .expressionList(let elements) = list else { return .inExpression(self, negated: negated, [list]) }
        return .inExpression(self, negated: negated, Array(elements))
    }
}
