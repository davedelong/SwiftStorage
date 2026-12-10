//
//  Projection+Set.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

extension Projection {

    /// Matches values whose set has this element.
    public func contains<E>(_ element: E) -> Filter<T> where V == Set<E> { containing(element) }

    /// Matches values whose set has the value of another property, as in `$0.tags.contains($0.favoriteTag)`. A nil is never an element.
    public func contains<U, E>(_ element: Projection<U, E>) -> Filter<T> where V == Set<E> { containing(element) }
    public func contains<U, E>(_ element: Projection<U, E?>) -> Filter<T> where V == Set<E> { containing(element) }

    /// Matches values whose set has an element matching `predicate`; an empty set never matches.
    public func contains<E>(where predicate: (Projection<E, E>) -> Filter<E>) -> Filter<T> where V == Set<E> { quantified(.any, predicate) }
    public func contains<E>(where predicate: (Projection<E, E>) -> Projection<E, Bool>) -> Filter<T> where V == Set<E> { quantified(.any, predicate) }

    /// Matches values whose set's elements all match `predicate`; an empty set always matches.
    public func allSatisfy<E>(_ predicate: (Projection<E, E>) -> Filter<E>) -> Filter<T> where V == Set<E> { quantified(.all, predicate) }
    public func allSatisfy<E>(_ predicate: (Projection<E, E>) -> Projection<E, Bool>) -> Filter<T> where V == Set<E> { quantified(.all, predicate) }

}
