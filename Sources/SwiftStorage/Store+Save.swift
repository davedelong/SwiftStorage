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
        var allValuesToSave: Array<Any> = [first]
        repeat allValuesToSave.append(each others)
        
        // check every value before writing any, so a bad one doesn't leave the others half-done
        var resolved = Array<(value: Any, type: TypeDescriptor)>()
        for value in allValuesToSave {
            guard let unwrapped = unwrap(value) else { throw .cannotSaveNilValue(type(of: value)) }
            
            let descriptor = TypeDescriptor.for(type(of: unwrapped))
            guard schema.directTable(for: descriptor.id) != nil else { throw .typeNotPartOfSchema(descriptor.rawType) }
            resolved.append((unwrapped, descriptor))
        }
        
        do {
            try connection.transaction { executor in
                var inserter = ValueInserter(schema: schema, executor: executor)
                for (value, type) in resolved {
                    try inserter.add(value, as: type)
                }
                try inserter.write()
            }
        } catch {
            throw .init(error)
        }
    }

}
