//
//  Matcher+Blob.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation

// Types stored as BLOB.

// MARK: - Data

extension Sequence where Element == Data {
    public func contains<T>(_ matcher: Matcher<T, Data>) -> Filter<T> { member(matcher) }
    public func contains<T>(_ matcher: Matcher<T, Data?>) -> Filter<T> { member(matcher) }
}

extension Sequence where Element == Data? {
    public func contains<T>(_ matcher: Matcher<T, Data?>) -> Filter<T> { member(matcher) }
}
