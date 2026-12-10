//
//  Projection+RawRepresentable.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

// Enums are stored by raw value; `FilterOperand` encodes them, and compiling throws if the raw type isn't storable.
extension Projection where V: RawRepresentable & Comparable {
    public static func < (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func < (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func < (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .less, rhs) }
    public static func <= (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func <= (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func <= (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .lessOrEqual, rhs) }
    public static func > (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func > (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func > (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .greater, rhs) }
    public static func >= (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
    public static func >= (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
    public static func >= (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .greaterOrEqual, rhs) }
}

// Enums can't be listed ahead of time; compiling throws if the raw type isn't storable.
extension Sequence where Element: RawRepresentable & Equatable {
    public func contains<T>(_ projection: Projection<T, Element>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, Element?>) -> Filter<T> { member(projection) }
}

extension Sequence {
    public func contains<T, W: RawRepresentable & Equatable>(_ projection: Projection<T, W?>) -> Filter<T> where Element == W? { member(projection) }
}
