//
//  Filter.swift
//  ORM
//
//  Created by Dave DeLong on 12/1/26.
//

import Foundation

/// A property of `T` (of type `V`) that a filter compares against.
///
/// It only records the property; whether it can be filtered on is decided when the filter runs against a schema.
/// Properties of a relationship are reached through it, and an optional relationship makes them optional,
/// like `?.` does:
///
/// ```swift
/// try await store.fetch(Person.self) { $0.address.city == "Portland" && $0.pet.name == nil }
/// ```
@dynamicMemberLookup
public struct Matcher<T, V>: Sendable {

    internal let operand: FilterOperand

    internal init(operand: FilterOperand) {
        self.operand = operand
    }

    /// The properties followed, leaving out dictionary keys.
    internal var path: Array<AnyKeyPath> {
        if case .path(let components) = operand { return components.keyPaths }
        return []
    }

    // Every V gets this, since the type system can't tell a stored type from a primitive;
    // following a primitive's property (like `$0.name.count`) throws when the filter runs.
    public subscript<X>(dynamicMember keyPath: KeyPath<V, X>) -> Matcher<T, X> {
        appending(keyPath)
    }

    // A Bool property is a filter wherever one is expected, as in `Filter(and: [$0.isActive, $0.age > 18])`.
    // Disfavored, so Swift takes it only where nothing but a Filter fits: elsewhere the property stays a Matcher,
    // `let x = $0.isActive` infers one, and `!$0.isActive` keeps meaning `== false` rather than `NOT (== true)`.
    @_disfavoredOverload
    public subscript(dynamicMember keyPath: KeyPath<V, Bool>) -> Filter<T> {
        Filter(appending(keyPath) as Matcher<T, Bool>)
    }

    public subscript<W, X>(dynamicMember keyPath: KeyPath<W, X>) -> Matcher<T, X?> where V == W? {
        appending(keyPath)
    }

    // flattens an optional property of an optional relationship, as `?.` would
    public subscript<W, X>(dynamicMember keyPath: KeyPath<W, X?>) -> Matcher<T, X?> where V == W? {
        appending(keyPath)
    }

    /// The value for `key`, or nil when the dictionary has none, like Swift's dictionary subscript.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.scores["math"] == 90 }
    /// ```
    public subscript<K, W>(key: K) -> Matcher<T, W?> where V == Dictionary<K, W> {
        appending(.key(FilterOperand(key)))
    }

    private func appending<X>(_ keyPath: AnyKeyPath) -> Matcher<T, X> {
        if case .path(let components) = operand {
            return Matcher<T, X>(operand: .path(components + [.property(keyPath)]))
        }
        return Matcher<T, X>(operand: .member(operand, keyPath))
    }

    private func appending<X>(_ component: PathComponent) -> Matcher<T, X> {
        if case .path(let components) = operand {
            return Matcher<T, X>(operand: .path(components + [component]))
        }
        // `??` and the like produce values with nothing stored to look up
        return Matcher<T, X>(operand: .member(operand, \Self.operand))
    }

}

extension Matcher where V == T {
    /// The root of a filter: `T` itself, whose properties are reached with dynamic member lookup.
    ///
    /// ```swift
    /// let person = Matcher<Person, Person>()
    /// let adults = person.age >= 18 && person.nickname == nil
    /// try await store.fetch(Person.self, matching: adults)
    /// ```
    public init() {
        self.init(operand: .path([]))
    }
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

// MARK: - Bool properties
//
// A Bool property stands for itself, as in `{ $0.isActive }`. Only a non-optional one: Swift doesn't treat a Bool? as a condition.

extension Filter {
    /// Matches values whose Bool property is true.
    public init(_ matcher: Matcher<T, Bool>) {
        self = matcher == true
    }
}

extension Matcher where V == Bool {
    public static prefix func ! (rhs: Self) -> Filter<T> { rhs == false }

    public static func && (lhs: Self, rhs: Self) -> Filter<T> { Filter(lhs) && Filter(rhs) }
    public static func && (lhs: Self, rhs: Filter<T>) -> Filter<T> { Filter(lhs) && rhs }
    public static func && (lhs: Filter<T>, rhs: Self) -> Filter<T> { lhs && Filter(rhs) }
    public static func || (lhs: Self, rhs: Self) -> Filter<T> { Filter(lhs) || Filter(rhs) }
    public static func || (lhs: Self, rhs: Filter<T>) -> Filter<T> { Filter(lhs) || rhs }
    public static func || (lhs: Filter<T>, rhs: Self) -> Filter<T> { lhs || Filter(rhs) }
}

// MARK: - Captured filters

/// A filter as written, independent of any schema. `FilterCompiler` turns it into SQL.
internal indirect enum FilterNode: Sendable {
    /// A literal condition; SQLite treats it as true when it's a nonzero number.
    case constant(SQLiteValue)
    case compare(FilterOperand, FilterOperator, FilterOperand)
    /// The operand is one of the values.
    case member(FilterOperand, Array<FilterOperand>)
    /// Some or every element of the collection the operand names matches the node, whose paths start at the element.
    case quantified(FilterOperand, Quantifier, FilterNode)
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

internal enum Quantifier: Sendable, Equatable {
    case any, all
}

internal enum FilterOperator: Sendable, Equatable {
    case equal, notEqual
    case less, lessOrEqual, greater, greaterOrEqual
    case contains, hasPrefix, hasSuffix
}

/// One step of a path: a stored property, or the value for a dictionary key.
internal enum PathComponent: Sendable {
    case property(AnyKeyPath)
    case key(FilterOperand)
}

extension Array where Element == PathComponent {
    var keyPaths: Array<AnyKeyPath> {
        compactMap { if case .property(let keyPath) = $0 { return keyPath } else { return nil } }
    }
}

internal indirect enum FilterOperand: Sendable {
    /// Steps followed from the filter's root, or from a collection's element; empty is the root itself.
    case path(Array<PathComponent>)
    // encoded when the filter is written, exactly as saving would encode it
    case value(SQLiteValue)
    /// A value that has no stored form; compiling the filter throws.
    case unsupported(TypeDescriptor)
    /// The first operand, or the second where the first is nil.
    case coalesce(FilterOperand, FilterOperand)
    /// A property of something that isn't a stored property (like the result of `??`); compiling the filter throws.
    case member(FilterOperand, AnyKeyPath)
    /// A value of a stored type, which a relationship can be compared to.
    case record(TypeDescriptor, RecordValue)

    init<T, V>(_ matcher: Matcher<T, V>) {
        self = matcher.operand
    }

    init<V>(_ value: V) {
        self = FilterOperand.encode(value, as: TypeDescriptor.for(V.self))
    }

    private static func encode(_ value: Any, as type: TypeDescriptor) -> FilterOperand {
        if let encoded = SQLiteValue(primitive: value) { return .value(encoded) }

        let resolved = type.resolvedTypeDescriptor
        guard let fields = resolved.fields else { return .unsupported(type) }
        guard let unwrapped = unwrap(value) else { return .value(.null) }

        // an Identifiable value is the row with its id, whatever its other fields hold now
        if let idField = resolved.idField {
            guard let id = unwrapped[keyPath: idField.keyPath], let encoded = SQLiteValue(primitive: id) else { return .unsupported(type) }
            return .record(resolved, .identity(encoded))
        }

        var encoded = Array<(String, FilterOperand)>()
        for field in fields {
            guard let fieldValue = unwrapped[keyPath: field.keyPath] else { return .unsupported(type) }
            let operand = encode(fieldValue, as: field.type)
            // nothing in a collection can be compared, so neither can a value holding one
            if case .unsupported = operand { return .unsupported(type) }
            encoded.append((field.name, operand))
        }
        return .record(resolved, .fields(encoded))
    }
}

internal enum RecordValue: Sendable {
    /// An `Identifiable` value's encoded id.
    case identity(SQLiteValue)
    /// Every stored field of any other value, by name.
    case fields(Array<(String, FilterOperand)>)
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
// relationship gets it too, compared the same way as a non-optional one.
extension Matcher {
    public static func == <W>(lhs: Self, rhs: W?) -> Filter<T> where V == W? { filter(lhs, .equal, rhs) }
    public static func == <W>(lhs: W?, rhs: Self) -> Filter<T> where V == W? { filter(lhs, .equal, rhs) }
    public static func == <W>(lhs: Self, rhs: Self) -> Filter<T> where V == W? { filter(lhs, .equal, rhs) }
    public static func != <W>(lhs: Self, rhs: W?) -> Filter<T> where V == W? { filter(lhs, .notEqual, rhs) }
    public static func != <W>(lhs: W?, rhs: Self) -> Filter<T> where V == W? { filter(lhs, .notEqual, rhs) }
    public static func != <W>(lhs: Self, rhs: Self) -> Filter<T> where V == W? { filter(lhs, .notEqual, rhs) }
}

// Enums are stored by raw value; `FilterOperand` encodes them, and compiling throws if the raw type isn't storable.
// Equatable too, so these outrank the stored-type extension below.
extension Matcher where V: RawRepresentable & Equatable {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
}

// A stored type, such as a relationship. An Identifiable value matches the row with its id; any other value matches
// when every stored field does. Values holding collections are rejected when the filter runs.
extension Matcher where V: Equatable {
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

// MARK: - Membership
//
// `[a, b].contains($0.x)` matches values whose property is one of the sequence's elements. As with the operators, there's
// one set per type the database can store, so the compiler rejects sequences of anything else. An optional property
// that's nil matches only when the sequence itself has a nil.

extension Sequence {
    fileprivate func member<T, V>(_ matcher: Matcher<T, V>) -> Filter<T> { Filter(.member(.init(matcher), map { FilterOperand($0) })) }
}

extension Sequence where Element == Bool {
    public func contains<T>(_ matcher: Matcher<T, Bool>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Bool?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Bool? {
    public func contains<T>(_ matcher: Matcher<T, Bool?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int8 {
    public func contains<T>(_ matcher: Matcher<T, Int8>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Int8?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int8? {
    public func contains<T>(_ matcher: Matcher<T, Int8?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int16 {
    public func contains<T>(_ matcher: Matcher<T, Int16>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Int16?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int16? {
    public func contains<T>(_ matcher: Matcher<T, Int16?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int32 {
    public func contains<T>(_ matcher: Matcher<T, Int32>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Int32?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int32? {
    public func contains<T>(_ matcher: Matcher<T, Int32?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int64 {
    public func contains<T>(_ matcher: Matcher<T, Int64>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Int64?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int64? {
    public func contains<T>(_ matcher: Matcher<T, Int64?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int {
    public func contains<T>(_ matcher: Matcher<T, Int>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Int?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int? {
    public func contains<T>(_ matcher: Matcher<T, Int?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt8 {
    public func contains<T>(_ matcher: Matcher<T, UInt8>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, UInt8?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt8? {
    public func contains<T>(_ matcher: Matcher<T, UInt8?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt16 {
    public func contains<T>(_ matcher: Matcher<T, UInt16>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, UInt16?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt16? {
    public func contains<T>(_ matcher: Matcher<T, UInt16?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt32 {
    public func contains<T>(_ matcher: Matcher<T, UInt32>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, UInt32?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt32? {
    public func contains<T>(_ matcher: Matcher<T, UInt32?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt64 {
    public func contains<T>(_ matcher: Matcher<T, UInt64>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, UInt64?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt64? {
    public func contains<T>(_ matcher: Matcher<T, UInt64?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt {
    public func contains<T>(_ matcher: Matcher<T, UInt>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, UInt?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt? {
    public func contains<T>(_ matcher: Matcher<T, UInt?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Float {
    public func contains<T>(_ matcher: Matcher<T, Float>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Float?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Float? {
    public func contains<T>(_ matcher: Matcher<T, Float?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Double {
    public func contains<T>(_ matcher: Matcher<T, Double>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Double?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Double? {
    public func contains<T>(_ matcher: Matcher<T, Double?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Date {
    public func contains<T>(_ matcher: Matcher<T, Date>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Date?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Date? {
    public func contains<T>(_ matcher: Matcher<T, Date?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Decimal {
    public func contains<T>(_ matcher: Matcher<T, Decimal>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Decimal?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Decimal? {
    public func contains<T>(_ matcher: Matcher<T, Decimal?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Character {
    public func contains<T>(_ matcher: Matcher<T, Character>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Character?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Character? {
    public func contains<T>(_ matcher: Matcher<T, Character?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == String {
    public func contains<T>(_ matcher: Matcher<T, String>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, String?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == String? {
    public func contains<T>(_ matcher: Matcher<T, String?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UUID {
    public func contains<T>(_ matcher: Matcher<T, UUID>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, UUID?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UUID? {
    public func contains<T>(_ matcher: Matcher<T, UUID?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == URL {
    public func contains<T>(_ matcher: Matcher<T, URL>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, URL?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == URL? {
    public func contains<T>(_ matcher: Matcher<T, URL?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Data {
    public func contains<T>(_ matcher: Matcher<T, Data>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Data?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Data? {
    public func contains<T>(_ matcher: Matcher<T, Data?>) -> Filter<T> { member(matcher) }
}

// Enums can't be listed ahead of time; compiling throws if the raw type isn't storable.
extension Sequence where Element: RawRepresentable & Equatable {
    public func contains<T>(_ matcher: Matcher<T, Element>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Element?>) -> Filter<T> { member(matcher) }
}

extension Sequence {
    public func contains<T, W: RawRepresentable & Equatable>(_ matcher: Matcher<T, W?>) -> Filter<T> where Element == W? { member(matcher) }
}

// Relationships can't be listed either. Identifiable is as close as the type system gets to "a stored type", so a
// relationship to anything else takes `==` and `||`. Disfavored, so an Identifiable enum isn't ambiguous.
extension Sequence where Element: Identifiable & Equatable {
    @_disfavoredOverload
    public func contains<T>(_ matcher: Matcher<T, Element>) -> Filter<T> { member(matcher) }
    @_disfavoredOverload
    public func contains<T>(_ matcher: Matcher<T, Element?>) -> Filter<T> { member(matcher) }
}

extension Sequence {
    @_disfavoredOverload
    public func contains<T, W: Identifiable & Equatable>(_ matcher: Matcher<T, W?>) -> Filter<T> where Element == W? { member(matcher) }
}

// MARK: - Optional relationships

extension Matcher {

    /// The property's value, or `defaultValue` where it's nil, like Swift's `??`.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { ($0.pet.age ?? 0) > 3 }
    /// ```
    public static func ?? <W>(lhs: Self, rhs: W) -> Matcher<T, W> where V == W? {
        Matcher<T, W>(operand: .coalesce(lhs.operand, FilterOperand(rhs)))
    }

}

// MARK: - Collections
//
// One set of methods per collection type. Elements aren't constrained, so a collection of something unstorable
// compiles here and is rejected when the filter runs. `count` and `isEmpty` need nothing here: dynamic member
// lookup already records `\Array<E>.count`, and the compiler recognizes it.

extension Matcher {

    fileprivate func quantified<E>(_ quantifier: Quantifier, _ predicate: (Matcher<E, E>) -> Filter<E>) -> Filter<T> {
        Filter(.quantified(operand, quantifier, predicate(Matcher<E, E>()).node))
    }

    fileprivate func quantified<E>(_ quantifier: Quantifier, _ predicate: (Matcher<E, E>) -> Matcher<E, Bool>) -> Filter<T> {
        quantified(quantifier) { Filter(predicate($0)) }
    }

    fileprivate func containing<E>(_ element: E) -> Filter<T> {
        Filter(.quantified(operand, .any, .compare(.path([]), .equal, FilterOperand(element))))
    }

    /// Matches values whose array has this element.
    public func contains<E>(_ element: E) -> Filter<T> where V == Array<E> { containing(element) }

    /// Matches values whose array has an element matching `predicate`; an empty array never matches.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.pets.contains { $0.age > 3 } }
    /// ```
    public func contains<E>(where predicate: (Matcher<E, E>) -> Filter<E>) -> Filter<T> where V == Array<E> { quantified(.any, predicate) }
    public func contains<E>(where predicate: (Matcher<E, E>) -> Matcher<E, Bool>) -> Filter<T> where V == Array<E> { quantified(.any, predicate) }

    /// Matches values whose array's elements all match `predicate`; an empty array always matches.
    public func allSatisfy<E>(_ predicate: (Matcher<E, E>) -> Filter<E>) -> Filter<T> where V == Array<E> { quantified(.all, predicate) }
    public func allSatisfy<E>(_ predicate: (Matcher<E, E>) -> Matcher<E, Bool>) -> Filter<T> where V == Array<E> { quantified(.all, predicate) }

    /// Matches values whose set has this element.
    public func contains<E>(_ element: E) -> Filter<T> where V == Set<E> { containing(element) }

    /// Matches values whose set has an element matching `predicate`; an empty set never matches.
    public func contains<E>(where predicate: (Matcher<E, E>) -> Filter<E>) -> Filter<T> where V == Set<E> { quantified(.any, predicate) }
    public func contains<E>(where predicate: (Matcher<E, E>) -> Matcher<E, Bool>) -> Filter<T> where V == Set<E> { quantified(.any, predicate) }

    /// Matches values whose set's elements all match `predicate`; an empty set always matches.
    public func allSatisfy<E>(_ predicate: (Matcher<E, E>) -> Filter<E>) -> Filter<T> where V == Set<E> { quantified(.all, predicate) }
    public func allSatisfy<E>(_ predicate: (Matcher<E, E>) -> Matcher<E, Bool>) -> Filter<T> where V == Set<E> { quantified(.all, predicate) }

    /// Matches values whose dictionary has this key.
    public func contains<K, W>(_ key: K) -> Filter<T> where V == Dictionary<K, W>.Keys { containing(key) }

    /// Matches values whose dictionary has a key matching `predicate`.
    public func contains<K, W>(where predicate: (Matcher<K, K>) -> Filter<K>) -> Filter<T> where V == Dictionary<K, W>.Keys { quantified(.any, predicate) }
    public func contains<K, W>(where predicate: (Matcher<K, K>) -> Matcher<K, Bool>) -> Filter<T> where V == Dictionary<K, W>.Keys { quantified(.any, predicate) }

    /// Matches values whose dictionary's keys all match `predicate`; an empty dictionary always matches.
    public func allSatisfy<K, W>(_ predicate: (Matcher<K, K>) -> Filter<K>) -> Filter<T> where V == Dictionary<K, W>.Keys { quantified(.all, predicate) }
    public func allSatisfy<K, W>(_ predicate: (Matcher<K, K>) -> Matcher<K, Bool>) -> Filter<T> where V == Dictionary<K, W>.Keys { quantified(.all, predicate) }

    /// Matches values whose dictionary has this value under some key.
    public func contains<K, W>(_ value: W) -> Filter<T> where V == Dictionary<K, W>.Values { containing(value) }

    /// Matches values whose dictionary has a value matching `predicate`.
    public func contains<K, W>(where predicate: (Matcher<W, W>) -> Filter<W>) -> Filter<T> where V == Dictionary<K, W>.Values { quantified(.any, predicate) }
    public func contains<K, W>(where predicate: (Matcher<W, W>) -> Matcher<W, Bool>) -> Filter<T> where V == Dictionary<K, W>.Values { quantified(.any, predicate) }

    /// Matches values whose dictionary's values all match `predicate`; an empty dictionary always matches.
    public func allSatisfy<K, W>(_ predicate: (Matcher<W, W>) -> Filter<W>) -> Filter<T> where V == Dictionary<K, W>.Values { quantified(.all, predicate) }
    public func allSatisfy<K, W>(_ predicate: (Matcher<W, W>) -> Matcher<W, Bool>) -> Filter<T> where V == Dictionary<K, W>.Values { quantified(.all, predicate) }

}
