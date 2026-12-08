//
//  ForEach+ObservedQuery.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import SwiftStorage
import SwiftUI

extension ForEach {

    /// Shows a view for each of a query's values.
    ///
    /// ```swift
    /// List {
    ///     ForEach(people) { person in Text(person.lastName) }
    /// }
    /// ```
    ///
    /// Each value is loaded when its row appears. `ForEach(people.values)` also works for `Identifiable` values, but it loads all of them.
    public init<T>(_ query: ObservedQuery<T>, @ViewBuilder content: @escaping (T) -> Content) where Data == LiveRowCollection<T>, ID == LiveRow.ID, Content: View {
        let values = query.values
        self.init(LiveRowCollection(values: values), id: \.id) { row in content(values[row.index]) }
    }
}

/// The position of one of a query's values, which may not be loaded yet.
public struct LiveRow: Identifiable {

    public struct ID: Hashable, Sendable {
        fileprivate let rowID: LiveRowID
    }

    public let id: ID
    fileprivate let index: Int
}

/// The positions of a query's values.
public struct LiveRowCollection<T>: RandomAccessCollection {

    fileprivate let values: ObservedValues<T>

    public var startIndex: Int { values.startIndex }
    public var endIndex: Int { values.endIndex }
    public subscript(index: Int) -> LiveRow { LiveRow(id: LiveRow.ID(rowID: values.rowID(at: index)), index: index) }
}
