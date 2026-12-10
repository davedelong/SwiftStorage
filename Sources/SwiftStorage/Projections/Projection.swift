//
//  Projection.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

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
public struct Projection<T, V>: Sendable {

    internal let operand: FilterOperand

    internal init(operand: FilterOperand) {
        self.operand = operand
    }

    /// The value the path starts from.
    internal var root: FilterRoot? {
        if case .path(let path) = operand { return path.root }
        return nil
    }

    /// The properties followed, leaving out dictionary keys.
    internal var path: Array<AnyKeyPath> {
        if case .path(let path) = operand { return path.keyPaths }
        return []
    }

    // Every V gets this, since the type system can't tell a stored type from a primitive;
    // following a primitive's property throws when the filter runs, apart from `count` and `isEmpty` of text and data.
    public subscript<X>(dynamicMember keyPath: KeyPath<V, X>) -> Projection<T, X> {
        appending(keyPath)
    }

    // A Bool property is a filter wherever one is expected, as in `Filter(and: [$0.isActive, $0.age > 18])`.
    // Disfavored, so Swift takes it only where nothing but a Filter fits: elsewhere the property stays a Projection,
    // `let x = $0.isActive` infers one, and `!$0.isActive` keeps meaning `== false` rather than `NOT (== true)`.
    @_disfavoredOverload
    public subscript(dynamicMember keyPath: KeyPath<V, Bool>) -> Filter<T> {
        Filter(appending(keyPath) as Projection<T, Bool>)
    }

    public subscript<W, X>(dynamicMember keyPath: KeyPath<W, X>) -> Projection<T, X?> where V == W? {
        appending(keyPath)
    }

    // flattens an optional property of an optional relationship, as `?.` would
    public subscript<W, X>(dynamicMember keyPath: KeyPath<W, X?>) -> Projection<T, X?> where V == W? {
        appending(keyPath)
    }

    /// The value for `key`, or nil when the dictionary has none, like Swift's dictionary subscript.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.scores["math"] == 90 }
    /// ```
    public subscript<K, W>(key: K) -> Projection<T, W?> where V == Dictionary<K, W> {
        appending(.key(FilterOperand(key)))
    }

    /// The array's element at `index`. Where the array is too short it's nil, rather than trapping like Swift's subscript.
    ///
    /// ```swift
    /// try await store.fetch(Post.self) { $0.tags[0] == "featured" }
    /// try await store.fetch(Post.self) { $0.tags[3] == nil }
    /// ```
    // Not optional by default, or Swift would take the array's own subscript through dynamic member lookup instead
    public subscript<E>(index: Int) -> Projection<T, E> where V == Array<E> {
        appending(.index(index))
    }

    @_disfavoredOverload
    public subscript<E>(index: Int) -> Projection<T, E?> where V == Array<E> {
        appending(.index(index))
    }

    private func appending<X>(_ keyPath: AnyKeyPath) -> Projection<T, X> {
        if let array = unwrap(V.self).0 as? any ArrayType.Type {
            if let size = FilterOperand.size(keyPath, of: operand, array) { return Projection<T, X>(operand: size) }
            if keyPath == array.firstKeyPath { return appending(.index(0)) }
            if keyPath == array.lastKeyPath { return appending(.last) }
        }
        if let computed = FilterOperand.computed(keyPath, of: operand) { return Projection<T, X>(operand: computed) }
        if case .path(let path) = operand {
            return Projection<T, X>(operand: .path(path.appending(.property(keyPath))))
        }
        return Projection<T, X>(operand: .member(operand, keyPath))
    }

    private func appending<X>(_ component: PathComponent) -> Projection<T, X> {
        if case .path(let path) = operand {
            return Projection<T, X>(operand: .path(path.appending(component)))
        }
        // `??` and the like produce values with nothing stored to look up
        return Projection<T, X>(operand: .member(operand, \Self.operand))
    }

}

extension Projection where V == T {
    /// The root of a filter: `T` itself, whose properties are reached with dynamic member lookup.
    ///
    /// ```swift
    /// let person = Projection<Person, Person>()
    /// let adults = person.age >= 18 && person.nickname == nil
    /// try await store.fetch(Person.self, matching: adults)
    /// ```
    ///
    /// A filter like this throws if it uses `person` only inside a nested closure that's also about a `Person`, because
    /// `person` could mean either one. Write the whole filter in a closure instead, and use the closure's argument.
    public init() {
        self.init(operand: .path(FilterPath(root: FilterRoot(T.self), [])))
    }
}

// MARK: - Operators
//
// Every Equatable type has `==` and `!=`. Ordering has one extension per non-optional type the database can store.
// Ordering follows the stored form, which differs from Swift for Decimal (text) and UInt64/UInt above Int64.max (bit pattern).

extension Projection {
    internal static func filter(_ lhs: Self, _ op: FilterOperator, _ rhs: V) -> Filter<T> { Filter(.compare(.init(lhs), op, .init(rhs))) }
    internal static func filter(_ lhs: V, _ op: FilterOperator, _ rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), op, .init(rhs))) }
    internal static func filter(_ lhs: Self, _ op: FilterOperator, _ rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), op, .init(rhs))) }
}

// MARK: - Membership
//
// `[a, b].contains($0.x)` matches values whose property is one of the sequence's elements. As with the operators, there's
// one set per type the database can store, then a fallback for relationships. An optional property that's nil matches
// only when the sequence itself has a nil.

extension Sequence {
    internal func member<T, V>(_ projection: Projection<T, V>) -> Filter<T> { Filter(.member(.init(projection), map { FilterOperand($0) })) }
}

// MARK: - Collections
//
// One set of methods per collection type. Elements aren't constrained, so a collection of something unstorable
// compiles here and is rejected when the filter runs. `count` and `isEmpty` need nothing here: dynamic member
// lookup already records `\Array<E>.count`, and the compiler recognizes it.

extension Projection {

    internal func quantified<E>(_ quantifier: Quantifier, _ predicate: (Projection<E, E>) -> Filter<E>) -> Filter<T> {
        let element = Projection<E, E>()
        return Filter(.quantified(operand, quantifier, predicate(element).node, element: element.root))
    }

    internal func quantified<E>(_ quantifier: Quantifier, _ predicate: (Projection<E, E>) -> Projection<E, Bool>) -> Filter<T> {
        quantified(quantifier) { Filter(predicate($0)) }
    }

    internal func containing<E>(_ element: E) -> Filter<T> {
        Filter(.quantified(operand, .any, .compare(.path([]), .equal, FilterOperand(element))))
    }

    internal func containing<U, E>(_ element: Projection<U, E>) -> Filter<T> {
        Filter(.quantified(operand, .any, .compare(.path([]), .equal, element.operand)))
    }

}
