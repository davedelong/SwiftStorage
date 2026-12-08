//
//  ObservedValues.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Observation

/// The results of a `ObservedQuery`.
///
/// They never change: when the database does, the query gets new ones.
///
/// Values are loaded in batches, the first time one of them is used. If that fails, because of a disk error or a row that
/// was edited by hand, it's a fatal error.
public struct ObservedValues<T>: RandomAccessCollection {

    internal let results: LiveResults<T>

    /// Whether these are still their query's latest results.
    ///
    /// It becomes false when the query replaces them, or is deallocated and so won't ever update them.
    /// Copies share it, and it's observable.
    public var isCurrent: Bool { results.isCurrent }

    public var startIndex: Int { 0 }
    public var endIndex: Int { results.count }

    /// Identifies a value without loading it.
    package func rowID(at index: Int) -> LiveRowID { LiveRowID(value: results.rows.ids[index]) }

    public subscript(index: Int) -> T {
        do {
            return try results.value(at: index)
        } catch {
            fatalError("Can't load a \(T.self): \(error)")
        }
    }
}

package struct LiveRowID: Hashable, Sendable {
    fileprivate let value: SQLiteValue
}

/// What copies of a `ObservedValues` share.
@Observable
internal final class LiveResults<T> {

    var isCurrent = true

    @ObservationIgnored let rows: LiveRows
    /// By batch.
    @ObservationIgnored private var builders = Dictionary<Int, ValueBuilder>()

    var count: Int { rows.ids.count }

    init(_ rows: LiveRows) {
        self.rows = rows
    }

    func value(at index: Int) throws -> T {
        let id = rows.ids[index]
        let batch = index / rows.batchSize
        if builders[batch] == nil {
            builders[batch] = ValueBuilder(schema: rows.schema, rows: try rows.batch(batch))
        }
        return try builders[batch]!.construct(rows.type, id: id) as! T
    }

    /// Called when these aren't the latest results any more.
    func retire() {
        isCurrent = false
        rows.loadRemaining()
    }
}
