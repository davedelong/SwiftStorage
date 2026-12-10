//
//  Projection+Blob.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation

// Types stored as BLOB.

// MARK: - Data

extension Sequence where Element == Data {
    public func contains<T>(_ projection: Projection<T, Data>) -> Filter<T> { member(projection) }
    public func contains<T>(_ projection: Projection<T, Data?>) -> Filter<T> { member(projection) }
}

extension Sequence where Element == Data? {
    public func contains<T>(_ projection: Projection<T, Data?>) -> Filter<T> { member(projection) }
}
