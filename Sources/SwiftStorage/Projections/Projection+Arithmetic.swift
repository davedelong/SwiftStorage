//
//  Projection+Arithmetic.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation

// Calculations on numbers, dates and text, done by the database:
//
//     try await store.fetch(Order.self) { $0.price * $0.quantity > 100 }
//
// Integer division and remainders round toward zero, like Swift's. Where Swift would trap the database doesn't: an integer that
// overflows becomes floating point, and dividing by zero gives NULL, which doesn't match. `Float`s are calculated as `Double`s.
// There's nothing for `Decimal`, which is stored as text so that it stays exact.

extension Projection {
    fileprivate static func calculate(_ lhs: FilterOperand, _ op: ArithmeticOperator, _ rhs: FilterOperand) -> Self {
        Projection(operand: .arithmetic(lhs, op, rhs))
    }
}

// MARK: - Integers

extension Projection where V: FixedWidthInteger {
    public static func + (lhs: Self, rhs: Self) -> Self { calculate(.init(lhs), .add, .init(rhs)) }
    public static func + (lhs: Self, rhs: V) -> Self { calculate(.init(lhs), .add, .init(rhs)) }
    public static func + (lhs: V, rhs: Self) -> Self { calculate(.init(lhs), .add, .init(rhs)) }
    public static func - (lhs: Self, rhs: Self) -> Self { calculate(.init(lhs), .subtract, .init(rhs)) }
    public static func - (lhs: Self, rhs: V) -> Self { calculate(.init(lhs), .subtract, .init(rhs)) }
    public static func - (lhs: V, rhs: Self) -> Self { calculate(.init(lhs), .subtract, .init(rhs)) }
    public static func * (lhs: Self, rhs: Self) -> Self { calculate(.init(lhs), .multiply, .init(rhs)) }
    public static func * (lhs: Self, rhs: V) -> Self { calculate(.init(lhs), .multiply, .init(rhs)) }
    public static func * (lhs: V, rhs: Self) -> Self { calculate(.init(lhs), .multiply, .init(rhs)) }
    public static func / (lhs: Self, rhs: Self) -> Self { calculate(.init(lhs), .divide, .init(rhs)) }
    public static func / (lhs: Self, rhs: V) -> Self { calculate(.init(lhs), .divide, .init(rhs)) }
    public static func / (lhs: V, rhs: Self) -> Self { calculate(.init(lhs), .divide, .init(rhs)) }
    public static func % (lhs: Self, rhs: Self) -> Self { calculate(.init(lhs), .remainder, .init(rhs)) }
    public static func % (lhs: Self, rhs: V) -> Self { calculate(.init(lhs), .remainder, .init(rhs)) }
    public static func % (lhs: V, rhs: Self) -> Self { calculate(.init(lhs), .remainder, .init(rhs)) }
}

extension Projection where V: FixedWidthInteger & SignedInteger {
    public static prefix func - (rhs: Self) -> Self { calculate(.value(.integer(0)), .subtract, .init(rhs)) }
}

// MARK: - Floating point

extension Projection where V: BinaryFloatingPoint {
    public static func + (lhs: Self, rhs: Self) -> Self { calculate(.init(lhs), .add, .init(rhs)) }
    public static func + (lhs: Self, rhs: V) -> Self { calculate(.init(lhs), .add, .init(rhs)) }
    public static func + (lhs: V, rhs: Self) -> Self { calculate(.init(lhs), .add, .init(rhs)) }
    public static func - (lhs: Self, rhs: Self) -> Self { calculate(.init(lhs), .subtract, .init(rhs)) }
    public static func - (lhs: Self, rhs: V) -> Self { calculate(.init(lhs), .subtract, .init(rhs)) }
    public static func - (lhs: V, rhs: Self) -> Self { calculate(.init(lhs), .subtract, .init(rhs)) }
    public static func * (lhs: Self, rhs: Self) -> Self { calculate(.init(lhs), .multiply, .init(rhs)) }
    public static func * (lhs: Self, rhs: V) -> Self { calculate(.init(lhs), .multiply, .init(rhs)) }
    public static func * (lhs: V, rhs: Self) -> Self { calculate(.init(lhs), .multiply, .init(rhs)) }
    public static func / (lhs: Self, rhs: Self) -> Self { calculate(.init(lhs), .divide, .init(rhs)) }
    public static func / (lhs: Self, rhs: V) -> Self { calculate(.init(lhs), .divide, .init(rhs)) }
    public static func / (lhs: V, rhs: Self) -> Self { calculate(.init(lhs), .divide, .init(rhs)) }

    public static prefix func - (rhs: Self) -> Self { calculate(.value(.real(0)), .subtract, .init(rhs)) }
}

// MARK: - Dates

extension Projection where V == Date {
    /// The number of seconds from `rhs` to `lhs`.
    ///
    /// ```swift
    /// try await store.fetch(Event.self) { $0.ends - $0.starts > 3600 }
    /// ```
    public static func - (lhs: Self, rhs: Self) -> Projection<T, TimeInterval> { interval(.init(lhs), .init(rhs)) }
    public static func - (lhs: Self, rhs: Date) -> Projection<T, TimeInterval> { interval(.init(lhs), .init(rhs)) }
    public static func - (lhs: Date, rhs: Self) -> Projection<T, TimeInterval> { interval(.init(lhs), .init(rhs)) }

    /// The number of seconds from `other` to this date, like `Date.timeIntervalSince(_:)`.
    public func timeIntervalSince(_ other: Self) -> Projection<T, TimeInterval> { self - other }
    public func timeIntervalSince(_ other: Date) -> Projection<T, TimeInterval> { self - other }

    /// The date some number of seconds later or earlier.
    public static func + (lhs: Self, rhs: TimeInterval) -> Self { calculate(.init(lhs), .add, .init(rhs)) }
    public static func + (lhs: Self, rhs: Projection<T, TimeInterval>) -> Self { calculate(.init(lhs), .add, .init(rhs)) }
    public static func - (lhs: Self, rhs: TimeInterval) -> Self { calculate(.init(lhs), .subtract, .init(rhs)) }
    public static func - (lhs: Self, rhs: Projection<T, TimeInterval>) -> Self { calculate(.init(lhs), .subtract, .init(rhs)) }

    private static func interval(_ lhs: FilterOperand, _ rhs: FilterOperand) -> Projection<T, TimeInterval> {
        // dates are stored as seconds
        Projection<T, TimeInterval>(operand: .arithmetic(lhs, .subtract, rhs))
    }
}

// MARK: - Text

extension Projection where V == String {
    /// The two strings joined together.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { $0.firstName + " " + $0.lastName == "Ann Lee" }
    /// ```
    public static func + (lhs: Self, rhs: Self) -> Self { calculate(.init(lhs), .concatenate, .init(rhs)) }
    public static func + (lhs: Self, rhs: V) -> Self { calculate(.init(lhs), .concatenate, .init(rhs)) }
    public static func + (lhs: V, rhs: Self) -> Self { calculate(.init(lhs), .concatenate, .init(rhs)) }
}
