//
//  File.swift
//  
//
//  Created by Dave DeLong on 6/16/24.
//

import Foundation

internal struct Bimap<L: Hashable, R: Hashable>: CustomStringConvertible {
    
    private var leftToRight: Dictionary<L, R>
    private var rightToLeft: Dictionary<R, L>
    
    internal var description: String {
        let pairs = leftToRight.map { "\($0) <-> \($1)" }.joined(separator: ", ")
        return "Bimap<\(L.self), \(R.self)>(\(leftToRight.count): \(pairs))"
    }
    
    internal init() {
        leftToRight = [:]
        rightToLeft = [:]
    }
    
    internal init(_ elements: any Collection<(L, R)>) {
        leftToRight = Dictionary(uniqueKeysWithValues: elements)
        rightToLeft = Dictionary(uniqueKeysWithValues: elements.map { ($1, $0) })
    }
    
    subscript(left: L) -> R? {
        get { leftToRight[left] }
        set {
            if let old = leftToRight.removeValue(forKey: left) { rightToLeft[old] = nil }
            if let newValue { pair(left, newValue) }
        }
    }
    
    subscript(right: R) -> L? {
        get { rightToLeft[right] }
        set {
            if let old = rightToLeft.removeValue(forKey: right) { leftToRight[old] = nil }
            if let newValue { pair(newValue, right) }
        }
    }
    
    /// Pairs the two, taking them from whatever they were paired with before.
    private mutating func pair(_ left: L, _ right: R) {
        if let old = leftToRight.updateValue(right, forKey: left) { rightToLeft[old] = nil }
        if let old = rightToLeft.updateValue(left, forKey: right) { leftToRight[old] = nil }
    }
}
