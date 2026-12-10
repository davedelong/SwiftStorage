//
//  Projection+Stored.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

// MARK: - Inverse relationships

extension Projection {

    /// The stored values that refer to this one with the property at `keyPath`, which the type itself needn't have a property for.
    ///
    /// It can be used like any other collection, though it's in no particular order:
    ///
    /// ```swift
    /// try await store.fetch(Pet.self) { $0.referrers(\Person.pets).contains { $0.age > 65 } }
    /// try await store.fetch(Pet.self) { $0.referrers(\Person.pets).isEmpty }
    /// ```
    public func referrers<Owner>(_ keyPath: KeyPath<Owner, V>) -> Projection<T, Array<Owner>> { referrers(at: keyPath) }
    public func referrers<Owner>(_ keyPath: KeyPath<Owner, V?>) -> Projection<T, Array<Owner>> { referrers(at: keyPath) }
    public func referrers<Owner>(_ keyPath: KeyPath<Owner, Array<V>>) -> Projection<T, Array<Owner>> { referrers(at: keyPath) }
    public func referrers<Owner>(_ keyPath: KeyPath<Owner, Set<V>>) -> Projection<T, Array<Owner>> { referrers(at: keyPath) }
    public func referrers<Owner, K>(_ keyPath: KeyPath<Owner, Dictionary<K, V>>) -> Projection<T, Array<Owner>> { referrers(at: keyPath) }

    private func referrers<Owner>(at keyPath: PartialKeyPath<Owner>) -> Projection<T, Array<Owner>> {
        Projection<T, Array<Owner>>(operand: .referrers(operand, owner: TypeDescriptor.for(Owner.self), keyPath))
    }

}

// MARK: - Subqueries

/// Every stored value of a type, for filters that depend on more than the value being filtered.
///
/// ```swift
/// // people who share a name with someone else
/// try await store.fetch(Person.self) { person in
///     Stored(Person.self).contains { $0.name == person.name && $0.id != person.id }
/// }
/// ```
public struct Stored<Element>: Sendable {

    public typealias ElementProjection = Projection<Element, Element>

    public init(_ type: Element.Type) { }

    private func elements<T>() -> Projection<T, Array<Element>> { Projection(operand: .stored(TypeDescriptor.for(Element.self))) }

    /// Matches if some stored value matches `predicate`.
    public func contains<T>(where predicate: (ElementProjection) -> Filter<Element>) -> Filter<T> { elements().contains(where: predicate) }
    public func contains<T>(where predicate: (ElementProjection) -> Projection<Element, Bool>) -> Filter<T> { elements().contains(where: predicate) }

    /// Matches if every stored value matches `predicate`, or there aren't any.
    public func allSatisfy<T>(_ predicate: (ElementProjection) -> Filter<Element>) -> Filter<T> { elements().allSatisfy(predicate) }
    public func allSatisfy<T>(_ predicate: (ElementProjection) -> Projection<Element, Bool>) -> Filter<T> { elements().allSatisfy(predicate) }

    /// The number of stored values matching `predicate`.
    public func count<T>(where predicate: (ElementProjection) -> Filter<Element> = { _ in Filter(and: []) }) -> Projection<T, Int> { elements().count(where: predicate) }
    public func count<T>(where predicate: (ElementProjection) -> Projection<Element, Bool>) -> Projection<T, Int> { elements().count(where: predicate) }

    // as for any collection: sums of nothing are 0, and the others are nil

    /// The sum of something about each stored value.
    public func sum<T, N: FixedWidthInteger>(_ value: (ElementProjection) -> Projection<Element, N>,
        where predicate: (ElementProjection) -> Filter<Element> = { _ in Filter(and: []) }) -> Projection<T, N> { elements().sum(value, where: predicate) }
    public func sum<T, N: BinaryFloatingPoint>(_ value: (ElementProjection) -> Projection<Element, N>,
        where predicate: (ElementProjection) -> Filter<Element> = { _ in Filter(and: []) }) -> Projection<T, N> { elements().sum(value, where: predicate) }

    /// The smallest of something about each stored value, as in `$0.age == Stored(Person.self).min(\.age)`.
    public func min<T, N: Comparable>(_ value: (ElementProjection) -> Projection<Element, N>,
        where predicate: (ElementProjection) -> Filter<Element> = { _ in Filter(and: []) }) -> Projection<T, N?> { elements().min(value, where: predicate) }

    /// The largest of something about each stored value.
    public func max<T, N: Comparable>(_ value: (ElementProjection) -> Projection<Element, N>,
        where predicate: (ElementProjection) -> Filter<Element> = { _ in Filter(and: []) }) -> Projection<T, N?> { elements().max(value, where: predicate) }

    /// The average of something about each stored value.
    public func average<T, N: Numeric>(_ value: (ElementProjection) -> Projection<Element, N>,
        where predicate: (ElementProjection) -> Filter<Element> = { _ in Filter(and: []) }) -> Projection<T, Double?> { elements().average(value, where: predicate) }

}
