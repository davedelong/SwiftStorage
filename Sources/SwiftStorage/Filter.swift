//
//  Filter.swift
//  ORM
//
//  Created by Dave DeLong on 12/1/26.
//

import Foundation
import Synchronization

/// A condition on values of `T`, built from `Projection`s and evaluated by the database.
public struct Filter<T>: Sendable {

    internal private(set) var node: FilterNode
    /// What the closure that built the filter calls the value being filtered, if a closure built it.
    internal private(set) var root: FilterRoot? = nil

    internal init(_ node: FilterNode) {
        self.node = node
    }

    /// The filter `build` returns for a value of `T`.
    internal init(_ build: (Projection<T, T>) -> Filter<T>) {
        let root = Projection<T, T>()
        self = build(root)
        self.root = root.root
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
    
    /// A filter on the value of an enclosing closure, for use in a nested one.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { person in
    ///     person.pets.contains { pet in pet.age > 10 || Filter(person.isAdmin) }
    /// }
    /// ```
    public init<U>(_ outer: Filter<U>) {
        self.node = outer.node
    }

    public init<U>(_ outer: Projection<U, Bool>) {
        self.init(Filter<U>(outer))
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
    /// The operand's text matches the regex.
    case matches(FilterOperand, FilterRegex)
    /// Some or every element of the collection the operand names matches the node, whose paths may start at `element`.
    case quantified(FilterOperand, Quantifier, FilterNode, element: FilterRoot? = nil)
    /// A condition built with SQLiteSyntax from its compiled arguments.
    case sql(FilterSQL)
    case and(Array<FilterNode>)
    case or(Array<FilterNode>)
    case not(FilterNode)

    /// Whether this is a condition everything meets.
    var isAlwaysTrue: Bool {
        if case .and(let nodes) = self { return nodes.isEmpty }
        return false
    }

    /// What the paths outside of any collection's elements start from, which can only be the value being filtered.
    var outermostRoots: Set<FilterRoot> {
        switch self {
            case .constant: return []
            case .compare(let lhs, _, let rhs): return lhs.outermostRoots.union(rhs.outermostRoots)
            case .member(let value, let others): return others.reduce(into: value.outermostRoots) { $0.formUnion($1.outermostRoots) }
            case .matches(let value, _): return value.outermostRoots
            case .quantified(let collection, _, _, _): return collection.outermostRoots
            case .and(let nodes), .or(let nodes): return nodes.reduce(into: []) { $0.formUnion($1.outermostRoots) }
            case .not(let node): return node.outermostRoots
            case .sql(let sql):
                return sql.arguments.reduce(into: []) { roots, argument in
                    switch argument {
                        case .list: break
                        case .operand(let operand): roots.formUnion(operand.outermostRoots)
                        case .filter(let node): roots.formUnion(node.outermostRoots)
                    }
                }
        }
    }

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

internal enum ArithmeticOperator: Sendable, Equatable {
    case add, subtract, multiply, divide, remainder
    /// Joins two strings.
    case concatenate
}

/// One step of a path: a stored property, the value for a dictionary key, or one element of an array.
internal enum PathComponent: Sendable {
    case property(AnyKeyPath)
    case key(FilterOperand)
    case index(Int)
    case last
}

/// The value a path starts from: the one being filtered, or an element of one of its collections.
///
/// Every `Projection()` is a different root, so a path written in a nested closure can start at the value of an enclosing one,
/// even when both have the same type.
internal struct FilterRoot: Hashable, Sendable {

    private static let nextID = Atomic<UInt64>(0)

    private let id: UInt64
    let type: TypeDescriptor

    init(_ type: any Any.Type) {
        self.id = FilterRoot.nextID.wrappingAdd(1, ordering: .relaxed).newValue
        self.type = TypeDescriptor.for(type)
    }
}

/// Steps followed from a root. No root means the innermost value: the element being tested, or the one being filtered.
internal struct FilterPath: Sendable, RandomAccessCollection, ExpressibleByArrayLiteral {

    let root: FilterRoot?
    let components: Array<PathComponent>

    init(root: FilterRoot? = nil, _ components: Array<PathComponent>) {
        self.root = root
        self.components = components
    }

    init(arrayLiteral elements: PathComponent...) {
        self.init(elements)
    }

    var startIndex: Int { components.startIndex }
    var endIndex: Int { components.endIndex }
    subscript(position: Int) -> PathComponent { components[position] }

    func appending(_ component: PathComponent) -> FilterPath {
        FilterPath(root: root, components + [component])
    }

    /// The same path without its last `count` steps.
    func dropping(last count: Int) -> FilterPath {
        FilterPath(root: root, Array(components.dropLast(count)))
    }

    /// The properties followed, leaving out dictionary keys and array indexes.
    var keyPaths: Array<AnyKeyPath> {
        components.compactMap { if case .property(let keyPath) = $0 { return keyPath } else { return nil } }
    }
}

internal indirect enum FilterOperand: Sendable {
    /// Steps followed from the value being filtered, or from a collection's element; empty is that value itself.
    case path(FilterPath)
    // encoded when the filter is written, exactly as saving would encode it
    case value(SQLiteValue)
    /// A value that has no stored form; compiling the filter throws.
    case unsupported(TypeDescriptor)
    /// The first operand, or the second where the first is nil.
    case coalesce(FilterOperand, FilterOperand)
    /// A property of something that isn't a stored property (like the result of `??`); compiling the filter throws.
    case member(FilterOperand, AnyKeyPath)
    /// The result of calling a Swift function with the operands' values.
    case call(FilterFunction, Array<FilterOperand>)
    /// The result of one of SQLite's functions.
    case sqlFunction(String, Array<FilterOperand>)
    /// Whether the operand equals the empty value of its type; nil where it's nil.
    case isEmpty(FilterOperand, SQLiteValue)
    /// A calculation; nil where either side is.
    case arithmetic(FilterOperand, ArithmeticOperator, FilterOperand)
    /// Something worked out from every element of the collection an operand names.
    case aggregate(FilterAggregate)
    /// Every stored value of a type, as a collection.
    case stored(TypeDescriptor)
    /// Every stored value of `owner` whose property at the key path is the operand, or a collection holding it.
    case referrers(FilterOperand, owner: TypeDescriptor, AnyKeyPath)
    /// A value of a stored type, which a relationship can be compared to.
    case record(TypeDescriptor, RecordValue)

    init<T, V>(_ projection: Projection<T, V>) {
        self = projection.operand
    }

    init<V>(_ value: V) {
        self = FilterOperand.encode(value, as: TypeDescriptor.for(V.self))
    }

    var outermostRoots: Set<FilterRoot> {
        switch self {
            case .path(let path): return path.root.map { [$0] } ?? []
            case .value, .unsupported, .stored, .record: return []
            case .coalesce(let l, let r), .arithmetic(let l, _, let r): return l.outermostRoots.union(r.outermostRoots)
            case .member(let operand, _), .isEmpty(let operand, _), .referrers(let operand, _, _): return operand.outermostRoots
            case .call(_, let arguments), .sqlFunction(_, let arguments): return arguments.reduce(into: []) { $0.formUnion($1.outermostRoots) }
            case .aggregate(let aggregate): return aggregate.collection.outermostRoots
        }
    }

    /// The value of a primitive's computed property, for the few the database can work out.
    static func computed(_ keyPath: AnyKeyPath, of operand: FilterOperand) -> FilterOperand? {
        switch keyPath {
            case \String.count: return .call(.characterCount, [operand])
            case \String.isEmpty: return .isEmpty(operand, .text(""))
            case \Data.count: return .sqlFunction("length", [operand])
            case \Data.isEmpty: return .isEmpty(operand, .blob(Data()))
            default: return nil
        }
    }

    /// The `count` or `isEmpty` of a collection that isn't a property.
    static func size(_ keyPath: AnyKeyPath, of collection: FilterOperand, _ type: any CollectionSizeKeyPaths.Type) -> FilterOperand? {
        switch collection {
            case .stored, .referrers: break
            default: return nil
        }
        let count = FilterOperand.aggregate(FilterAggregate(function: .count, collection: collection, condition: .and([])))
        if keyPath == type.countKeyPath { return count }
        if keyPath == type.isEmptyKeyPath { return .isEmpty(count, .integer(0)) }
        return nil
    }

    private static func encode(_ value: Any, as type: TypeDescriptor) -> FilterOperand {
        if let encoded = SQLiteValue(primitive: value) { return .value(encoded) }

        let resolved = type.resolvedTypeDescriptor
        guard let fields = resolved.fields else { return .unsupported(type) }
        guard let unwrapped = unwrap(value) else { return .value(.null) }

        // an Identifiable value is the row with its id, whatever its other fields hold now
        if resolved.isIdentifiable {
            guard let encoded = resolved.storedID(of: unwrapped) else { return .unsupported(type) }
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

/// A calculation over the elements of a collection. Paths in `value` and `condition` may start at `element`.
internal struct FilterAggregate: Sendable {

    enum Function: Sendable {
        case count
        /// The sum of integers, or 0 when there aren't any elements.
        case sum
        /// The sum of floating point numbers, or 0 when there aren't any elements.
        case total
        // nil when there aren't any elements
        case minimum, maximum, average
    }

    let function: Function
    let collection: FilterOperand
    var element: FilterRoot?
    /// What's calculated for each element; nothing for `count`.
    var value: FilterOperand?
    /// Which elements are included.
    let condition: FilterNode
}

internal enum RecordValue: Sendable {
    /// An `Identifiable` value's encoded id.
    case identity(SQLiteValue)
    /// Every stored field of any other value, by name.
    case fields(Array<(String, FilterOperand)>)
}
