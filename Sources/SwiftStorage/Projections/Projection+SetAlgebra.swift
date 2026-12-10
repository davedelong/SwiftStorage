//
//  Projection+SetAlgebra.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

// A collection compared with another one, like Swift's sets are. Arrays can be too; their order and duplicates don't matter.

extension Projection {

    fileprivate func isSuperset<E>(ofElements elements: some Sequence<E>) -> Filter<T> {
        Filter(.and(elements.map { containing($0).node }))
    }

    fileprivate func isSubset<E>(ofElements elements: some Sequence<E>) -> Filter<T> {
        Filter(.quantified(operand, .all, .member(.path([]), elements.map { FilterOperand($0) })))
    }

    fileprivate func overlaps<E>(elements: some Sequence<E>) -> Filter<T> {
        Filter(.quantified(operand, .any, .member(.path([]), elements.map { FilterOperand($0) })))
    }

    /// Whether some or every element is also in `other`.
    fileprivate func elements<U, W, E>(_ quantifier: Quantifier, areIn other: Projection<U, W>, _ type: E.Type) -> FilterNode {
        let element = Projection<E, E>()
        return .quantified(operand, quantifier, other.containing(element).node, element: element.root)
    }

}

// MARK: - Set

extension Projection {

    /// Matches values whose set has all of these elements.
    ///
    /// ```swift
    /// try await store.fetch(Post.self) { $0.tags.isSuperset(of: ["swift", "sql"]) }
    /// ```
    public func isSuperset<E>(of elements: some Sequence<E>) -> Filter<T> where V == Set<E> { isSuperset(ofElements: elements) }

    /// Matches values whose set has only these elements, though maybe not all of them. An empty set always matches.
    public func isSubset<E>(of elements: some Sequence<E>) -> Filter<T> where V == Set<E> { isSubset(ofElements: elements) }

    /// Matches values whose set has none of these elements. An empty set always matches.
    public func isDisjoint<E>(with elements: some Sequence<E>) -> Filter<T> where V == Set<E> { !overlaps(elements: elements) }

    // the same, against another collection property

    /// Matches values whose set has all of another set's elements.
    public func isSuperset<U, E>(of other: Projection<U, Set<E>>) -> Filter<T> where V == Set<E> { Filter(other.elements(.all, areIn: self, E.self)) }

    /// Matches values whose set's elements are all in another set.
    public func isSubset<U, E>(of other: Projection<U, Set<E>>) -> Filter<T> where V == Set<E> { Filter(elements(.all, areIn: other, E.self)) }

    /// Matches values whose set has no elements in common with another set.
    public func isDisjoint<U, E>(with other: Projection<U, Set<E>>) -> Filter<T> where V == Set<E> { !Filter(elements(.any, areIn: other, E.self)) }

}

// MARK: - Array

extension Projection {

    /// Matches values whose array has all of these elements.
    ///
    /// ```swift
    /// try await store.fetch(Post.self) { $0.tags.isSuperset(of: ["swift", "sql"]) }
    /// ```
    public func isSuperset<E>(of elements: some Sequence<E>) -> Filter<T> where V == Array<E> { isSuperset(ofElements: elements) }

    /// Matches values whose array has only these elements, though maybe not all of them. An empty array always matches.
    public func isSubset<E>(of elements: some Sequence<E>) -> Filter<T> where V == Array<E> { isSubset(ofElements: elements) }

    /// Matches values whose array has none of these elements. An empty array always matches.
    public func isDisjoint<E>(with elements: some Sequence<E>) -> Filter<T> where V == Array<E> { !overlaps(elements: elements) }

    // the same, against another collection property

    /// Matches values whose array has all of another array's elements.
    public func isSuperset<U, E>(of other: Projection<U, Array<E>>) -> Filter<T> where V == Array<E> { Filter(other.elements(.all, areIn: self, E.self)) }

    /// Matches values whose array's elements are all in another array.
    public func isSubset<U, E>(of other: Projection<U, Array<E>>) -> Filter<T> where V == Array<E> { Filter(elements(.all, areIn: other, E.self)) }

    /// Matches values whose array has no elements in common with another array.
    public func isDisjoint<U, E>(with other: Projection<U, Array<E>>) -> Filter<T> where V == Array<E> { !Filter(elements(.any, areIn: other, E.self)) }

}
