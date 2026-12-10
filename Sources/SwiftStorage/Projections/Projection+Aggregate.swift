//
//  Projection+Aggregate.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

// Numbers worked out from the elements of an array, a set, or a dictionary's keys or values:
//
//     try await store.fetch(Person.self) { $0.pets.count { $0.age > 10 } >= 2 }
//     try await store.fetch(Person.self) { $0.orders.sum(\.total) > 500 }
//
// Each can leave out elements with `where:`. Anything else that's a `Collection`, like a String, compiles here and is rejected
// when the filter runs.

extension Projection where V: Collection {

    private func aggregate<R>(_ function: FilterAggregate.Function, _ element: Projection<V.Element, V.Element>,
                              value: FilterOperand? = nil, where condition: Filter<V.Element>) -> Projection<T, R> {
        Projection<T, R>(operand: .aggregate(FilterAggregate(function: function, collection: operand, element: element.root,
                                                          value: value, condition: condition.node)))
    }

    private func aggregate<N, R>(_ function: FilterAggregate.Function, _ value: (Projection<V.Element, V.Element>) -> Projection<V.Element, N>,
                                 _ predicate: (Projection<V.Element, V.Element>) -> Filter<V.Element>) -> Projection<T, R> {
        let element = Projection<V.Element, V.Element>()
        return aggregate(function, element, value: value(element).operand, where: predicate(element))
    }

    // MARK: Counting

    /// The number of elements matching `predicate`.
    public func count(where predicate: (Projection<V.Element, V.Element>) -> Filter<V.Element>) -> Projection<T, Int> {
        let element = Projection<V.Element, V.Element>()
        return aggregate(.count, element, where: predicate(element))
    }
    public func count(where predicate: (Projection<V.Element, V.Element>) -> Projection<V.Element, Bool>) -> Projection<T, Int> {
        count { Filter(predicate($0)) }
    }

    // MARK: Sums
    //
    // 0 when there aren't any elements. The fetch throws if a sum of integers overflows.

    /// The sum of something about each element, as in `$0.orders.sum(\.total)`.
    public func sum<N: FixedWidthInteger>(_ value: (Projection<V.Element, V.Element>) -> Projection<V.Element, N>,
        where predicate: (Projection<V.Element, V.Element>) -> Filter<V.Element> = { _ in Filter(and: []) }) -> Projection<T, N> { aggregate(.sum, value, predicate) }

    /// The sum of something about each element, as in `$0.orders.sum(\.total)`.
    public func sum<N: BinaryFloatingPoint>(_ value: (Projection<V.Element, V.Element>) -> Projection<V.Element, N>,
        where predicate: (Projection<V.Element, V.Element>) -> Filter<V.Element> = { _ in Filter(and: []) }) -> Projection<T, N> { aggregate(.total, value, predicate) }

    /// The sum of the elements.
    public func sum() -> Projection<T, V.Element> where V.Element: FixedWidthInteger { sum { $0 } }
    public func sum() -> Projection<T, V.Element> where V.Element: BinaryFloatingPoint { sum { $0 } }

    // MARK: Smallest, largest and average
    //
    // nil when there aren't any elements. Ordering follows the stored form, as it does for the operators.

    /// The smallest of something about each element, as in `$0.pets.min(\.age)`.
    public func min<N: Comparable>(_ value: (Projection<V.Element, V.Element>) -> Projection<V.Element, N>,
        where predicate: (Projection<V.Element, V.Element>) -> Filter<V.Element> = { _ in Filter(and: []) }) -> Projection<T, N?> { aggregate(.minimum, value, predicate) }

    /// The largest of something about each element, as in `$0.pets.max(\.age)`.
    public func max<N: Comparable>(_ value: (Projection<V.Element, V.Element>) -> Projection<V.Element, N>,
        where predicate: (Projection<V.Element, V.Element>) -> Filter<V.Element> = { _ in Filter(and: []) }) -> Projection<T, N?> { aggregate(.maximum, value, predicate) }

    /// The smallest element.
    public func min() -> Projection<T, V.Element?> where V.Element: Comparable { min { $0 } }

    /// The largest element.
    public func max() -> Projection<T, V.Element?> where V.Element: Comparable { max { $0 } }

    /// The average of something about each element, as in `$0.reviews.average(\.stars)`.
    public func average<N: Numeric>(_ value: (Projection<V.Element, V.Element>) -> Projection<V.Element, N>,
        where predicate: (Projection<V.Element, V.Element>) -> Filter<V.Element> = { _ in Filter(and: []) }) -> Projection<T, Double?> { aggregate(.average, value, predicate) }

    /// The average of the elements.
    public func average() -> Projection<T, Double?> where V.Element: Numeric { average { $0 } }

}
