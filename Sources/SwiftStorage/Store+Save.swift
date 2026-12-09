//
//  Store+Save.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

extension Store {

    /// Inserts each value, along with every value it references, in a single transaction.
    ///
    /// Each value's type must be part of the schema. An `Identifiable` value whose id is already stored
    /// updates that row and replaces its collections; one that appears more than once in a call is written once.
    /// If anything fails, nothing from the call is kept.
    public func save<A, each T>(_ first: A, _ others: repeat each T) throws(StoreError) {
        var values: Array<Any> = [first]
        repeat values.append(each others)
        try write { try $0.save(values) }
    }

}
