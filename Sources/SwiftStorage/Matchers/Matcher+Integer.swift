//
//  Matcher+Integer.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

// Types stored as INTEGER.

// MARK: - Bool

extension Matcher where V == Bool {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
}

extension Sequence where Element == Bool {
    public func contains<T>(_ matcher: Matcher<T, Bool>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Bool?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Bool? {
    public func contains<T>(_ matcher: Matcher<T, Bool?>) -> Filter<T> { member(matcher) }
}

// MARK: - Bool properties
//
// A Bool property stands for itself, as in `{ $0.isActive }`. Only a non-optional one: Swift doesn't treat a Bool? as a condition.

extension Filter {
    /// Matches values whose Bool property is true.
    public init(_ matcher: Matcher<T, Bool>) {
        self = matcher == true
    }
}

extension Matcher where V == Bool {
    public static prefix func ! (rhs: Self) -> Filter<T> { rhs == false }

    public static func && (lhs: Self, rhs: Self) -> Filter<T> { Filter(lhs) && Filter(rhs) }
    public static func && (lhs: Self, rhs: Filter<T>) -> Filter<T> { Filter(lhs) && rhs }
    public static func && (lhs: Filter<T>, rhs: Self) -> Filter<T> { lhs && Filter(rhs) }
    public static func || (lhs: Self, rhs: Self) -> Filter<T> { Filter(lhs) || Filter(rhs) }
    public static func || (lhs: Self, rhs: Filter<T>) -> Filter<T> { Filter(lhs) || rhs }
    public static func || (lhs: Filter<T>, rhs: Self) -> Filter<T> { lhs || Filter(rhs) }
}

// MARK: - Int8

extension Matcher where V == Int8 {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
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

extension Sequence where Element == Int8 {
    public func contains<T>(_ matcher: Matcher<T, Int8>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Int8?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int8? {
    public func contains<T>(_ matcher: Matcher<T, Int8?>) -> Filter<T> { member(matcher) }
}

// MARK: - Int16

extension Matcher where V == Int16 {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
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

extension Sequence where Element == Int16 {
    public func contains<T>(_ matcher: Matcher<T, Int16>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Int16?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int16? {
    public func contains<T>(_ matcher: Matcher<T, Int16?>) -> Filter<T> { member(matcher) }
}

// MARK: - Int32

extension Matcher where V == Int32 {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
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

extension Sequence where Element == Int32 {
    public func contains<T>(_ matcher: Matcher<T, Int32>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Int32?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int32? {
    public func contains<T>(_ matcher: Matcher<T, Int32?>) -> Filter<T> { member(matcher) }
}

// MARK: - Int64

extension Matcher where V == Int64 {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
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

extension Sequence where Element == Int64 {
    public func contains<T>(_ matcher: Matcher<T, Int64>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Int64?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int64? {
    public func contains<T>(_ matcher: Matcher<T, Int64?>) -> Filter<T> { member(matcher) }
}

// MARK: - Int

extension Matcher where V == Int {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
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

extension Sequence where Element == Int {
    public func contains<T>(_ matcher: Matcher<T, Int>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Int?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Int? {
    public func contains<T>(_ matcher: Matcher<T, Int?>) -> Filter<T> { member(matcher) }
}

// MARK: - UInt8

extension Matcher where V == UInt8 {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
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

extension Sequence where Element == UInt8 {
    public func contains<T>(_ matcher: Matcher<T, UInt8>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, UInt8?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt8? {
    public func contains<T>(_ matcher: Matcher<T, UInt8?>) -> Filter<T> { member(matcher) }
}

// MARK: - UInt16

extension Matcher where V == UInt16 {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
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

extension Sequence where Element == UInt16 {
    public func contains<T>(_ matcher: Matcher<T, UInt16>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, UInt16?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt16? {
    public func contains<T>(_ matcher: Matcher<T, UInt16?>) -> Filter<T> { member(matcher) }
}

// MARK: - UInt32

extension Matcher where V == UInt32 {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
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

extension Sequence where Element == UInt32 {
    public func contains<T>(_ matcher: Matcher<T, UInt32>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, UInt32?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt32? {
    public func contains<T>(_ matcher: Matcher<T, UInt32?>) -> Filter<T> { member(matcher) }
}

// MARK: - UInt64

extension Matcher where V == UInt64 {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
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

extension Sequence where Element == UInt64 {
    public func contains<T>(_ matcher: Matcher<T, UInt64>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, UInt64?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt64? {
    public func contains<T>(_ matcher: Matcher<T, UInt64?>) -> Filter<T> { member(matcher) }
}

// MARK: - UInt

extension Matcher where V == UInt {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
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

extension Sequence where Element == UInt {
    public func contains<T>(_ matcher: Matcher<T, UInt>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, UInt?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == UInt? {
    public func contains<T>(_ matcher: Matcher<T, UInt?>) -> Filter<T> { member(matcher) }
}
