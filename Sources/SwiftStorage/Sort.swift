//
//  Sort.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

/// One thing to sort stored values of `T` by.
///
/// ```swift
/// try await store.fetchAll(Person.self) { $0.lastName.ascending() }
/// ```
public struct Sort<T>: Sendable {

    /// Where nils go.
    public enum Nils: Sendable {
        case first, last
    }

    internal let operand: FilterOperand
    internal let isAscending: Bool
    internal let nils: Nils?
    /// What the closure that built the sort calls the value being sorted.
    internal private(set) var root: FilterRoot? = nil

    /// The sorts `build` returns for a value of `T`.
    internal static func sorts(_ build: (Projection<T, T>) -> Array<Sort<T>>) -> Array<Sort<T>> {
        let root = Projection<T, T>()
        return build(root).map { sort in
            var sort = sort
            sort.root = root.root
            return sort
        }
    }
}

extension Projection {

    /// Sorts by this property, smallest first. Nils come before everything else, unless `nils` says otherwise.
    ///
    /// Anything a filter can compare can be sorted by, such as `$0.name.lowercased()`, `$0.address.city` or `$0.pets.count`.
    /// The order is the one the filter operators use; for text, that's by Unicode value, so uppercase comes before lowercase.
    public func ascending(nils: Sort<T>.Nils? = nil) -> Sort<T> { Sort(operand: operand, isAscending: true, nils: nils) }

    /// Sorts by this property, largest first. Nils come after everything else, unless `nils` says otherwise.
    public func descending(nils: Sort<T>.Nils? = nil) -> Sort<T> { Sort(operand: operand, isAscending: false, nils: nils) }

}

/// Lists the things to sort by; each settles ties left by the ones before it.
@resultBuilder
public enum SortBuilder<T> {
    public static func buildExpression(_ sort: Sort<T>) -> Array<Sort<T>> { [sort] }
    public static func buildExpression(_ sorts: Array<Sort<T>>) -> Array<Sort<T>> { sorts }
    public static func buildBlock(_ sorts: Array<Sort<T>>...) -> Array<Sort<T>> { sorts.flatMap { $0 } }
    public static func buildOptional(_ sorts: Array<Sort<T>>?) -> Array<Sort<T>> { sorts ?? [] }
    public static func buildEither(first sorts: Array<Sort<T>>) -> Array<Sort<T>> { sorts }
    public static func buildEither(second sorts: Array<Sort<T>>) -> Array<Sort<T>> { sorts }
    public static func buildArray(_ sorts: Array<Array<Sort<T>>>) -> Array<Sort<T>> { sorts.flatMap { $0 } }
}
