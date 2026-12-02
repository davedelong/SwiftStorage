//
//  Filter.swift
//  ORM
//
//  Created by Dave DeLong on 12/1/26.
//

import Foundation

/// The root of a filter: each property of `T` it's asked for becomes a `Matcher` for that property.
///
/// ```swift
/// try await store.fetch(Person.self) { $0.age >= 18 && $0.nickname == nil }
/// ```
@dynamicMemberLookup
public struct Base<T> {

    internal init() { }

    public subscript<V>(dynamicMember keyPath: KeyPath<T, V>) -> Matcher<T, V> {
        Matcher(path: [keyPath])
    }

}

/// A property of `T` (of type `V`) that a filter compares against.
///
/// It only records the property; whether it can be filtered on is decided when the filter runs against a schema.
public struct Matcher<T, V>: Sendable {
    // one component per table hop, so relationships can append to it later
    internal let path: Array<AnyKeyPath>
}

/// A condition on values of `T`, built from `Matcher`s and evaluated by the database.
public struct Filter<T>: Sendable {

    internal var node: FilterNode

    internal init(_ node: FilterNode) {
        self.node = node
    }
    
    public static prefix func ! (rhs: Self) -> Self { rhs.negated() }

    public static func && (lhs: Self, rhs: Self) -> Self {
        Filter(.and(lhs.node.conjuncts + rhs.node.conjuncts))
    }

    public static func || (lhs: Self, rhs: Self) -> Self {
        Filter(.or(lhs.node.disjuncts + rhs.node.disjuncts))
    }
    
    public init(and: Array<Filter<T>>) {
        self.node = .and(and.map(\.node))
    }
    
    public init(or: Array<Filter<T>>) {
        self.node = .or(or.map(\.node))
    }
    
    public mutating func and(_ other: Self) {
        if case .and(let array) = node {
            node = .and(array + [other.node])
        } else {
            node = .and([node, other.node])
        }
    }
    
    public mutating func or(_ other: Self) {
        if case .or(let array) = node {
            node = .or(array + [other.node])
        } else {
            node = .or([node, other.node])
        }
    }
    
    public mutating func negate() {
        if case .not(let filterNode) = node {
            node = filterNode
        } else {
            node = .not(node)
        }
    }
    
    public func negated() -> Self {
        if case .not(let filterNode) = node { return Filter(filterNode) }
        return Filter(.not(node))
    }

}

// MARK: - Captured filters

/// A filter as written, independent of any schema. `FilterCompiler` turns it into SQL.
internal indirect enum FilterNode: Sendable {
    /// A literal condition; SQLite treats it as true when it's a nonzero number.
    case constant(SQLiteValue)
    case compare(FilterOperand, FilterOperator, FilterOperand)
    /// The operand is one of the values.
    case member(FilterOperand, Array<FilterOperand>)
    case and(Array<FilterNode>)
    case or(Array<FilterNode>)
    case not(FilterNode)

    fileprivate var conjuncts: Array<FilterNode> {
        if case .and(let nodes) = self { return nodes }
        return [self]
    }

    fileprivate var disjuncts: Array<FilterNode> {
        if case .or(let nodes) = self { return nodes }
        return [self]
    }
}

internal enum FilterOperator: Sendable, Equatable {
    case equal, notEqual
    case less, lessOrEqual, greater, greaterOrEqual
    case contains, hasPrefix, hasSuffix
}

internal enum FilterOperand: Sendable {
    case path(Array<AnyKeyPath>)
    // encoded when the filter is written, exactly as saving would encode it
    case value(SQLiteValue)
    /// A value that has no stored form; compiling the filter throws.
    case unsupported(TypeDescriptor)

    init<T, V>(_ matcher: Matcher<T, V>) {
        self = .path(matcher.path)
    }

    init<V>(_ value: V) {
        if let encoded = SQLiteValue(primitive: value) {
            self = .value(encoded)
        } else {
            self = .unsupported(TypeDescriptor.for(V.self))
        }
    }
}

// MARK: - Operators
//
// One extension per non-optional type the database can store, so the compiler rejects filters on anything else.
// Ordering follows the stored form, which differs from Swift for Decimal (text) and UInt64/UInt above Int64.max (bit pattern).

extension Matcher {
    fileprivate static func filter(_ lhs: Self, _ op: FilterOperator, _ rhs: V) -> Filter<T> { Filter(.compare(.init(lhs), op, .init(rhs))) }
    fileprivate static func filter(_ lhs: V, _ op: FilterOperator, _ rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), op, .init(rhs))) }
    fileprivate static func filter(_ lhs: Self, _ op: FilterOperator, _ rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), op, .init(rhs))) }
}

extension Matcher where V == Bool {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
}

extension Matcher where V == Int8 {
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

extension Matcher where V == Int16 {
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

extension Matcher where V == Int32 {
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

extension Matcher where V == Int64 {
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

extension Matcher where V == Int {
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

extension Matcher where V == UInt8 {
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

extension Matcher where V == UInt16 {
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

extension Matcher where V == UInt32 {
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

extension Matcher where V == UInt64 {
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

extension Matcher where V == UInt {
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

extension Matcher where V == Float {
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

extension Matcher where V == Double {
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

extension Matcher where V == Date {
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
}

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

extension Matcher where V == URL {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
}

extension Matcher where V == Data {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
}

// Every optional gets equality, since nil is always storable. The wrapped type isn't constrained, so an optional
// of something unstorable (like a relationship) compiles here and is rejected when the filter runs.
extension Matcher {
    public static func == <W>(lhs: Self, rhs: W?) -> Filter<T> where V == W? { filter(lhs, .equal, rhs) }
    public static func == <W>(lhs: W?, rhs: Self) -> Filter<T> where V == W? { filter(lhs, .equal, rhs) }
    public static func == <W>(lhs: Self, rhs: Self) -> Filter<T> where V == W? { filter(lhs, .equal, rhs) }
    public static func != <W>(lhs: Self, rhs: W?) -> Filter<T> where V == W? { filter(lhs, .notEqual, rhs) }
    public static func != <W>(lhs: W?, rhs: Self) -> Filter<T> where V == W? { filter(lhs, .notEqual, rhs) }
    public static func != <W>(lhs: Self, rhs: Self) -> Filter<T> where V == W? { filter(lhs, .notEqual, rhs) }
}

// Enums are stored by raw value; `FilterOperand` encodes them, and compiling throws if the raw type isn't storable.
extension Matcher where V: RawRepresentable {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
}

extension Matcher where V: RawRepresentable & Comparable {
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

extension Sequence where Element: Equatable {

    /// Matches values whose property is one of this sequence's elements.
    public func contains<T>(_ matcher: Matcher<T, Element>) -> Filter<T> {
        Filter(.member(.init(matcher), map { FilterOperand($0) }))
    }

    /// Matches values whose optional property is one of this sequence's elements; `nil` never matches.
    public func contains<T>(_ matcher: Matcher<T, Element?>) -> Filter<T> {
        Filter(.member(.init(matcher), map { FilterOperand($0) }))
    }

}
