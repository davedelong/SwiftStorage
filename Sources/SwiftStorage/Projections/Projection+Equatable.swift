//
//  Projection+Equatable.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

// A primitive, or a stored type such as a relationship. Of those, an Identifiable value matches the row with its id; any other value matches
// when every stored field does. Values holding collections are rejected when the filter runs.
extension Projection where V: Equatable {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
}

// A stored type, such as a relationship, compared the way `==` compares it. Any Equatable type fits, so a sequence of
// something unstorable is rejected when the filter runs. Disfavored, so the per-type overloads win wherever they fit.
extension Sequence where Element: Equatable {
    @_disfavoredOverload
    public func contains<T>(_ projection: Projection<T, Element>) -> Filter<T> { member(projection) }
    @_disfavoredOverload
    public func contains<T>(_ projection: Projection<T, Element?>) -> Filter<T> { member(projection) }
}
