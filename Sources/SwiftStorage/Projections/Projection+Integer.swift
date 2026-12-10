//
//  Projection+Integer.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

// Types stored as INTEGER.

// MARK: - Bool

extension Sequence where Element == Bool {
    public func contains<T>(_ projection: Projection<T, Bool>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, Bool?>) -> Filter<T> { member(projection) }
}

extension Sequence where Element == Bool? {
    public func contains<T>(_ projection: Projection<T, Bool?>) -> Filter<T> { member(projection) }
}

// MARK: - Bool properties
//
// A Bool property stands for itself, as in `{ $0.isActive }`. Only a non-optional one: Swift doesn't treat a Bool? as a condition.

extension Filter {
    /// Matches values whose Bool property is true.
    public init(_ projection: Projection<T, Bool>) {
        self = projection == true
    }
}

extension Projection where V == Bool {
    public static prefix func ! (rhs: Self) -> Filter<T> { rhs == false }

    public static func && (lhs: Self, rhs: Self) -> Filter<T> { Filter(lhs) && Filter(rhs) }
    public static func && (lhs: Self, rhs: Filter<T>) -> Filter<T> { Filter(lhs) && rhs }
    public static func && (lhs: Filter<T>, rhs: Self) -> Filter<T> { lhs && Filter(rhs) }
    public static func || (lhs: Self, rhs: Self) -> Filter<T> { Filter(lhs) || Filter(rhs) }
    public static func || (lhs: Self, rhs: Filter<T>) -> Filter<T> { Filter(lhs) || rhs }
    public static func || (lhs: Filter<T>, rhs: Self) -> Filter<T> { lhs || Filter(rhs) }
}

// MARK: - Int8

extension Projection where V == Int8 {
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
    public func contains<T>(_ projection: Projection<T, Int8>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, Int8?>) -> Filter<T> { member(projection) }
}

extension Sequence where Element == Int8? {
    public func contains<T>(_ projection: Projection<T, Int8?>) -> Filter<T> { member(projection) }
}

// MARK: - Int16

extension Projection where V == Int16 {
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
    public func contains<T>(_ projection: Projection<T, Int16>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, Int16?>) -> Filter<T> { member(projection) }
}

extension Sequence where Element == Int16? {
    public func contains<T>(_ projection: Projection<T, Int16?>) -> Filter<T> { member(projection) }
}

// MARK: - Int32

extension Projection where V == Int32 {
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
    public func contains<T>(_ projection: Projection<T, Int32>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, Int32?>) -> Filter<T> { member(projection) }
}

extension Sequence where Element == Int32? {
    public func contains<T>(_ projection: Projection<T, Int32?>) -> Filter<T> { member(projection) }
}

// MARK: - Int64

extension Projection where V == Int64 {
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
    public func contains<T>(_ projection: Projection<T, Int64>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, Int64?>) -> Filter<T> { member(projection) }
}

extension Sequence where Element == Int64? {
    public func contains<T>(_ projection: Projection<T, Int64?>) -> Filter<T> { member(projection) }
}

// MARK: - Int

extension Projection where V == Int {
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
    public func contains<T>(_ projection: Projection<T, Int>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, Int?>) -> Filter<T> { member(projection) }
}

extension Sequence where Element == Int? {
    public func contains<T>(_ projection: Projection<T, Int?>) -> Filter<T> { member(projection) }
}

// MARK: - UInt8

extension Projection where V == UInt8 {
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
    public func contains<T>(_ projection: Projection<T, UInt8>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, UInt8?>) -> Filter<T> { member(projection) }
}

extension Sequence where Element == UInt8? {
    public func contains<T>(_ projection: Projection<T, UInt8?>) -> Filter<T> { member(projection) }
}

// MARK: - UInt16

extension Projection where V == UInt16 {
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
    public func contains<T>(_ projection: Projection<T, UInt16>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, UInt16?>) -> Filter<T> { member(projection) }
}

extension Sequence where Element == UInt16? {
    public func contains<T>(_ projection: Projection<T, UInt16?>) -> Filter<T> { member(projection) }
}

// MARK: - UInt32

extension Projection where V == UInt32 {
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
    public func contains<T>(_ projection: Projection<T, UInt32>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, UInt32?>) -> Filter<T> { member(projection) }
}

extension Sequence where Element == UInt32? {
    public func contains<T>(_ projection: Projection<T, UInt32?>) -> Filter<T> { member(projection) }
}

// MARK: - UInt64

extension Projection where V == UInt64 {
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
    public func contains<T>(_ projection: Projection<T, UInt64>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, UInt64?>) -> Filter<T> { member(projection) }
}

extension Sequence where Element == UInt64? {
    public func contains<T>(_ projection: Projection<T, UInt64?>) -> Filter<T> { member(projection) }
}

// MARK: - UInt

extension Projection where V == UInt {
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
    public func contains<T>(_ projection: Projection<T, UInt>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, UInt?>) -> Filter<T> { member(projection) }
}

extension Sequence where Element == UInt? {
    public func contains<T>(_ projection: Projection<T, UInt?>) -> Filter<T> { member(projection) }
}
