//
//  Projection+Range.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

// `(18 ..< 65).contains($0.age)` matches values whose property is in the range, by comparing it to the bounds. Integer ranges
// are sequences too, but these are more specific than `Sequence.contains`, so the elements are never listed out.
//
// Ordering follows the stored form, as it does for the operators. An optional property that's nil isn't in any range.

extension Projection {

    internal func within(_ lower: V?, _ upper: (bound: V, op: FilterOperator)?) -> Filter<T> {
        Filter(.and(bounds(lower.map(FilterOperand.init), upper.map { (FilterOperand($0.bound), $0.op) })))
    }

    internal func within<W>(_ lower: W?, _ upper: (bound: W, op: FilterOperator)?) -> Filter<T> where V == W? {
        // NULL compares as NULL, which `!` would keep as NULL; Swift says a nil is simply not in the range
        let present = FilterNode.compare(operand, .notEqual, .value(.null))
        return Filter(.and([present] + bounds(lower.map(FilterOperand.init), upper.map { (FilterOperand($0.bound), $0.op) })))
    }

    private func bounds(_ lower: FilterOperand?, _ upper: (FilterOperand, FilterOperator)?) -> Array<FilterNode> {
        var nodes = Array<FilterNode>()
        if let lower { nodes.append(.compare(operand, .greaterOrEqual, lower)) }
        if let upper { nodes.append(.compare(operand, upper.1, upper.0)) }
        return nodes
    }

}

extension Range {
    /// Matches values whose property is in the range.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { (18 ..< 65).contains($0.age) }
    /// ```
    public func contains<T>(_ projection: Projection<T, Bound>) -> Filter<T> { projection.within(lowerBound, (upperBound, .less)) }
    public func contains<T>(_ projection: Projection<T, Bound?>) -> Filter<T> { projection.within(lowerBound, (upperBound, .less)) }
}

extension ClosedRange {
    /// Matches values whose property is in the range.
    public func contains<T>(_ projection: Projection<T, Bound>) -> Filter<T> { projection.within(lowerBound, (upperBound, .lessOrEqual)) }
    public func contains<T>(_ projection: Projection<T, Bound?>) -> Filter<T> { projection.within(lowerBound, (upperBound, .lessOrEqual)) }
}

extension PartialRangeFrom {
    /// Matches values whose property is in the range.
    public func contains<T>(_ projection: Projection<T, Bound>) -> Filter<T> { projection.within(lowerBound, nil) }
    public func contains<T>(_ projection: Projection<T, Bound?>) -> Filter<T> { projection.within(lowerBound, nil) }
}

extension PartialRangeUpTo {
    /// Matches values whose property is in the range.
    public func contains<T>(_ projection: Projection<T, Bound>) -> Filter<T> { projection.within(nil, (upperBound, .less)) }
    public func contains<T>(_ projection: Projection<T, Bound?>) -> Filter<T> { projection.within(nil, (upperBound, .less)) }
}

extension PartialRangeThrough {
    /// Matches values whose property is in the range.
    public func contains<T>(_ projection: Projection<T, Bound>) -> Filter<T> { projection.within(nil, (upperBound, .lessOrEqual)) }
    public func contains<T>(_ projection: Projection<T, Bound?>) -> Filter<T> { projection.within(nil, (upperBound, .lessOrEqual)) }
}
