//
//  Projection+Outer.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

// Comparing a collection's element with a value from an enclosing closure:
//
//     try await store.fetch(Person.self) { person in
//         person.pets.contains { pet in pet.name == person.favoritePet }
//     }
//
// The element can be on either side; which filter comes out depends on the closure it's in. These overlap with the per-type
// operators when both sides are the same type, and those are more specific. A type the database can't store is rejected
// when the filter runs.

extension Projection where V: Equatable {
    public static func == <U>(lhs: Self, rhs: Projection<U, V>) -> Filter<T> { Filter(.compare(.init(lhs), .equal, .init(rhs))) }
    public static func == <U>(lhs: Projection<U, V>, rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), .equal, .init(rhs))) }
    public static func != <U>(lhs: Self, rhs: Projection<U, V>) -> Filter<T> { Filter(.compare(.init(lhs), .notEqual, .init(rhs))) }
    public static func != <U>(lhs: Projection<U, V>, rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), .notEqual, .init(rhs))) }
}

extension Projection where V: Comparable {
    public static func < <U>(lhs: Self, rhs: Projection<U, V>) -> Filter<T> { Filter(.compare(.init(lhs), .less, .init(rhs))) }
    public static func < <U>(lhs: Projection<U, V>, rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), .less, .init(rhs))) }
    public static func <= <U>(lhs: Self, rhs: Projection<U, V>) -> Filter<T> { Filter(.compare(.init(lhs), .lessOrEqual, .init(rhs))) }
    public static func <= <U>(lhs: Projection<U, V>, rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), .lessOrEqual, .init(rhs))) }
    public static func > <U>(lhs: Self, rhs: Projection<U, V>) -> Filter<T> { Filter(.compare(.init(lhs), .greater, .init(rhs))) }
    public static func > <U>(lhs: Projection<U, V>, rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), .greater, .init(rhs))) }
    public static func >= <U>(lhs: Self, rhs: Projection<U, V>) -> Filter<T> { Filter(.compare(.init(lhs), .greaterOrEqual, .init(rhs))) }
    public static func >= <U>(lhs: Projection<U, V>, rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), .greaterOrEqual, .init(rhs))) }
}

// MARK: - Optional and not

// Swift wraps the other side to compare an optional with something that isn't, as in `$0.age == Stored(Person.self).max(\.age)`.

extension Projection where V: Equatable {
    public static func == (lhs: Self, rhs: Projection<T, V?>) -> Filter<T> { Filter(.compare(.init(lhs), .equal, .init(rhs))) }
    public static func == (lhs: Projection<T, V?>, rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), .equal, .init(rhs))) }
    public static func != (lhs: Self, rhs: Projection<T, V?>) -> Filter<T> { Filter(.compare(.init(lhs), .notEqual, .init(rhs))) }
    public static func != (lhs: Projection<T, V?>, rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), .notEqual, .init(rhs))) }

    public static func == <U>(lhs: Self, rhs: Projection<U, V?>) -> Filter<T> { Filter(.compare(.init(lhs), .equal, .init(rhs))) }
    public static func == <U>(lhs: Projection<U, V?>, rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), .equal, .init(rhs))) }
    public static func != <U>(lhs: Self, rhs: Projection<U, V?>) -> Filter<T> { Filter(.compare(.init(lhs), .notEqual, .init(rhs))) }
    public static func != <U>(lhs: Projection<U, V?>, rhs: Self) -> Filter<T> { Filter(.compare(.init(lhs), .notEqual, .init(rhs))) }
}
