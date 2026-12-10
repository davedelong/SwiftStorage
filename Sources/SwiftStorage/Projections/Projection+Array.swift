//
//  Projection+Array.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

extension Projection {

    /// Matches values whose array has this element.
    public func contains<E>(_ element: E) -> Filter<T> where V == Array<E> { containing(element) }

    /// Matches values whose array has the value of another property, as in `$0.tags.contains($0.favoriteTag)`. A nil is never an element.
    public func contains<U, E>(_ element: Projection<U, E>) -> Filter<T> where V == Array<E> { containing(element) }
    public func contains<U, E>(_ element: Projection<U, E?>) -> Filter<T> where V == Array<E> { containing(element) }

    /// Matches values whose array has an element matching `predicate`; an empty array never matches.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.pets.contains { $0.age > 3 } }
    /// ```
    public func contains<E>(where predicate: (Projection<E, E>) -> Filter<E>) -> Filter<T> where V == Array<E> { quantified(.any, predicate) }
    public func contains<E>(where predicate: (Projection<E, E>) -> Projection<E, Bool>) -> Filter<T> where V == Array<E> { quantified(.any, predicate) }

    /// Matches values whose array's elements all match `predicate`; an empty array always matches.
    public func allSatisfy<E>(_ predicate: (Projection<E, E>) -> Filter<E>) -> Filter<T> where V == Array<E> { quantified(.all, predicate) }
    public func allSatisfy<E>(_ predicate: (Projection<E, E>) -> Projection<E, Bool>) -> Filter<T> where V == Array<E> { quantified(.all, predicate) }

}
