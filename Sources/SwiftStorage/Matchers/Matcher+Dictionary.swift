//
//  Matcher+Dictionary.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

extension Matcher {

    /// Matches values whose dictionary has an element whose key and value together match `predicate`.
    ///
    /// ```swift
    /// try await store.fetch(Student.self) { $0.scores.contains { $0.key.hasPrefix("math") && $0.value > 90 } }
    /// ```
    public func contains<K, W>(where predicate: (Matcher<Dictionary<K, W>.Element, Dictionary<K, W>.Element>) -> Filter<Dictionary<K, W>.Element>) -> Filter<T> where V == Dictionary<K, W> { quantified(.any, predicate) }
    public func contains<K, W>(where predicate: (Matcher<Dictionary<K, W>.Element, Dictionary<K, W>.Element>) -> Matcher<Dictionary<K, W>.Element, Bool>) -> Filter<T> where V == Dictionary<K, W> { quantified(.any, predicate) }

    /// Matches values whose dictionary's elements all match `predicate`; an empty dictionary always matches.
    public func allSatisfy<K, W>(_ predicate: (Matcher<Dictionary<K, W>.Element, Dictionary<K, W>.Element>) -> Filter<Dictionary<K, W>.Element>) -> Filter<T> where V == Dictionary<K, W> { quantified(.all, predicate) }
    public func allSatisfy<K, W>(_ predicate: (Matcher<Dictionary<K, W>.Element, Dictionary<K, W>.Element>) -> Matcher<Dictionary<K, W>.Element, Bool>) -> Filter<T> where V == Dictionary<K, W> { quantified(.all, predicate) }

    /// Matches values whose dictionary has this key.
    public func contains<K, W>(_ key: K) -> Filter<T> where V == Dictionary<K, W>.Keys { containing(key) }
    public func contains<U, K, W>(_ key: Matcher<U, K>) -> Filter<T> where V == Dictionary<K, W>.Keys { containing(key) }
    public func contains<U, K, W>(_ key: Matcher<U, K?>) -> Filter<T> where V == Dictionary<K, W>.Keys { containing(key) }

    /// Matches values whose dictionary has a key matching `predicate`.
    public func contains<K, W>(where predicate: (Matcher<K, K>) -> Filter<K>) -> Filter<T> where V == Dictionary<K, W>.Keys { quantified(.any, predicate) }
    public func contains<K, W>(where predicate: (Matcher<K, K>) -> Matcher<K, Bool>) -> Filter<T> where V == Dictionary<K, W>.Keys { quantified(.any, predicate) }

    /// Matches values whose dictionary's keys all match `predicate`; an empty dictionary always matches.
    public func allSatisfy<K, W>(_ predicate: (Matcher<K, K>) -> Filter<K>) -> Filter<T> where V == Dictionary<K, W>.Keys { quantified(.all, predicate) }
    public func allSatisfy<K, W>(_ predicate: (Matcher<K, K>) -> Matcher<K, Bool>) -> Filter<T> where V == Dictionary<K, W>.Keys { quantified(.all, predicate) }

    /// Matches values whose dictionary has this value under some key.
    public func contains<K, W>(_ value: W) -> Filter<T> where V == Dictionary<K, W>.Values { containing(value) }
    public func contains<U, K, W>(_ value: Matcher<U, W>) -> Filter<T> where V == Dictionary<K, W>.Values { containing(value) }
    public func contains<U, K, W>(_ value: Matcher<U, W?>) -> Filter<T> where V == Dictionary<K, W>.Values { containing(value) }

    /// Matches values whose dictionary has a value matching `predicate`.
    public func contains<K, W>(where predicate: (Matcher<W, W>) -> Filter<W>) -> Filter<T> where V == Dictionary<K, W>.Values { quantified(.any, predicate) }
    public func contains<K, W>(where predicate: (Matcher<W, W>) -> Matcher<W, Bool>) -> Filter<T> where V == Dictionary<K, W>.Values { quantified(.any, predicate) }

    /// Matches values whose dictionary's values all match `predicate`; an empty dictionary always matches.
    public func allSatisfy<K, W>(_ predicate: (Matcher<W, W>) -> Filter<W>) -> Filter<T> where V == Dictionary<K, W>.Values { quantified(.all, predicate) }
    public func allSatisfy<K, W>(_ predicate: (Matcher<W, W>) -> Matcher<W, Bool>) -> Filter<T> where V == Dictionary<K, W>.Values { quantified(.all, predicate) }

}
