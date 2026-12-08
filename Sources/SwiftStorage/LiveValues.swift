//
//  LiveValues.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Observation

/// The results of a `LiveQuery`.
///
/// They never change: when the database does, the query gets new ones.
public struct LiveValues<T>: RandomAccessCollection {

    internal let results: LiveResults<T>

    /// Whether these are still their query's latest results.
    ///
    /// It becomes false when the query replaces them, or is deallocated and so won't ever update them.
    /// Copies share it, and it's observable.
    public var isCurrent: Bool { results.isCurrent }

    public var startIndex: Int { 0 }
    public var endIndex: Int { results.count }

    public subscript(index: Int) -> T {
        do {
            return try results.value(at: index)
        } catch {
            fatalError("Can't load a \(T.self): \(error)")
        }
    }
}

/// What copies of a `LiveValues` share.
@Observable
internal final class LiveResults<T> {

    var isCurrent = true

    @ObservationIgnored private let ids: Array<SQLiteValue>
    @ObservationIgnored private var builder: ValueBuilder

    var count: Int { ids.count }

    init(_ rows: LiveRows) {
        self.ids = rows.ids
        self.builder = ValueBuilder(schema: rows.schema, rows: rows.rows)
    }

    func value(at index: Int) throws -> T {
        try builder.construct(.for(T.self), id: ids[index]) as! T
    }
}

/// The rows a live query found. Values are built from them by whichever actor uses them.
internal struct LiveRows: Sendable {
    let schema: Schema
    var ids = Array<SQLiteValue>()
    var rows = StoredRows()
}
