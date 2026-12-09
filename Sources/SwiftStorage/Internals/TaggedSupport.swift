//
//  TaggedSupport.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

// Adopters turn on the package's "Tagged" trait to store `Tagged` ids as references to the values they identify.
// Without it, there's no dependency on swift-tagged at all.

#if Tagged
import Tagged

/// Whether the package was built with support for `Tagged` ids.
internal let supportsTaggedIDs = true
#else
/// Whether the package was built with support for `Tagged` ids.
internal let supportsTaggedIDs = false
#endif
