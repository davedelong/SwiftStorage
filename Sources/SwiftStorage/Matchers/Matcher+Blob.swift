//
//  Matcher+Blob.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation

// Types stored as BLOB.

// MARK: - Data

extension Matcher where V == Data {
    public static func == (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func == (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .equal, rhs) }
    public static func != (lhs: Self, rhs: V) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: V, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
    public static func != (lhs: Self, rhs: Self) -> Filter<T> { filter(lhs, .notEqual, rhs) }
}

extension Sequence where Element == Data {
    public func contains<T>(_ matcher: Matcher<T, Data>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Data?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Data? {
    public func contains<T>(_ matcher: Matcher<T, Data?>) -> Filter<T> { member(matcher) }
}
