//
//  Matcher+RawRepresentable.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

// Enums are stored by raw value; `FilterOperand` encodes them, and compiling throws if the raw type isn't storable.
// Equatable too, so these outrank the stored-type extension in Matcher+Equatable.
extension Matcher where V: RawRepresentable & Equatable {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
}

extension Matcher where V: RawRepresentable & Comparable {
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
    public func contains<T>(_ matcher: Matcher<T, Element>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Element?>) -> Filter<T> { member(matcher) }
}

extension Sequence {
    public func contains<T, W: RawRepresentable & Equatable>(_ matcher: Matcher<T, W?>) -> Filter<T> where Element == W? { member(matcher) }
}
