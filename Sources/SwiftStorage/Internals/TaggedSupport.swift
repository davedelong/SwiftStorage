//
//  TaggedSupport.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

// Adopters turn on the package's "Tagged" trait to store `Tagged` ids as references to the values they identify.
// Without it, there's no dependency on swift-tagged at all, and a `Tagged` is stored as its raw value, like any other `RawRepresentable`.

/// An id that says which type it identifies.
internal protocol TaggedReference {
    /// The type the id is tagged with.
    static var taggedType: any Any.Type { get }
}

#if Tagged
import Tagged

extension Tagged: TaggedReference {
    static var taggedType: any Any.Type { Tag.self }
}

/// Whether the package was built with support for `Tagged` ids.
internal let supportsTaggedIDs = true
#else
/// Whether the package was built with support for `Tagged` ids.
internal let supportsTaggedIDs = false
#endif

extension TypeDescriptor {

    /// The type of the stored values that this refers to, if it's (an optional of) one of their ids.
    ///
    /// That's a `Tagged` whose tag is an `Identifiable` type with it as its `id`, and whose raw value is a primitive.
    /// A field of this type is stored as the id, with a foreign key to the value it refers to.
    var referencedType: TypeDescriptor? {
        let (unwrapped, _) = unwrap(rawType)
        guard let tagged = unwrapped as? any TaggedReference.Type, isSingleValue else { return nil }
        let target = TypeDescriptor.for(tagged.taggedType)
        guard target.isComposite, let id = target.idField, id.type.id == ObjectIdentifier(unwrapped) else { return nil }
        return target
    }
}
