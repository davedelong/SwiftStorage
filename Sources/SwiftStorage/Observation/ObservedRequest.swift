//
//  ObservedRequest.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import Observation

/// Something built from what's in a store, which is built again whenever the store changes in a way that could change it.
///
/// ```swift
/// let profile = store.observe { reader in
///     Profile(person: try reader.fetch(Person.self, id: id), posts: try reader.fetch(Post.self) { $0.author.id == id })
/// }
/// ```
///
/// It belongs to the actor that creates it, and updates there for as long as something holds onto it.
///
/// Everything it fetches is built each time, so it suits values that are small. A long list should be an `ObservedQuery`
/// instead, from `Store.observe(_:)`, which only builds the values that are used.
@Observable
public final class ObservedRequest<Value> {

    /// The latest value; nil until the first one arrives.
    public private(set) var value: Value?

    /// Whether the first value has arrived.
    public private(set) var isLoaded = false

    /// Why the last attempt to build a value failed. `value` is the one from before that.
    public private(set) var error: StoreError?

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let observation: LiveObservation
    /// Whether a new value is the same as the old one, so it needn't replace it; nil if they can't be compared.
    @ObservationIgnored private let isEqual: ((Value, Value) -> Bool)?

    internal init(_ store: Store, owner: isolated any Actor, isEqual: ((Value, Value) -> Bool)?) {
        self.store = store
        self.observation = LiveObservation(store, owner: owner)
        self.isEqual = isEqual
    }

    /// Builds the value differently.
    ///
    /// ```swift
    /// profile.setRequest { reader in try Profile(reader, id: newID) }
    /// ```
    ///
    /// The old value stays until there's a new one.
    public func setRequest(_ request: @escaping @Sendable (borrowing Store.Reader) throws -> sending Value) {
        let store = store
        observation.start(for: self, run: {
            let version = store.notifier.version
            let (result, tables) = await store.readRecordingTables(request)
            // what it fetches can depend on what it found, so what to wait for is found again each time
            return LiveStep(update: result.map { Optional($0) }, next: (tables, version))
        }, receive: { request, result in
            request.receive(result)
        })
    }

    /// Builds the value from what different queries find.
    ///
    /// ```swift
    /// feed.setRequest(Query(Post.self, limit: 50), Query(Person.self) { $0.isFollowed }) { posts, people in
    ///     Feed(posts: posts, following: people)
    /// }
    /// ```
    ///
    /// As with `Store.observe(_:isolation:merge:)`, `merge` is called on the actor this belongs to, and only when what
    /// the queries find has changed. The old value stays until there's a new one.
    public func setRequest<each T>(_ queries: repeat Query<each T>, merge: @escaping (repeat Array<each T>) -> Value) {
        let store = store
        let latest = LatestRows()
        observation.start(for: self, run: {
            await fetchValues(repeat each queries, from: store, since: latest)
        }, receive: { request, result in
            // only ever what `fetchValues` builds for these queries
            request.receive(result.map { built in
                built.map { built in
                    let arrays = (built.values as! Box<(repeat Array<each T>)>).value
                    return merge(repeat each arrays)
                }
            })
        })
    }

    private func receive(_ result: Result<Value?, StoreError>) {
        switch result {
            case .success(let new):
                if let new, (value.flatMap { old in isEqual?(old, new) } ?? false) == false {
                    value = new
                }
                if isLoaded == false { isLoaded = true }
                if error != nil { error = nil }
            case .failure(let error):
                self.error = error
        }
    }
}

/// The rows that a query found, which can be compared with the ones it found before.
internal struct FetchedRows<T>: Sendable {

    let rows: LiveRows

    /// Builds the values.
    func values() throws(StoreError) -> Array<T> {
        do {
            var builder = ValueBuilder(schema: rows.schema, rows: try rows.batch(0))
            return try rows.ids.map { try builder.construct(rows.type, id: $0) as! T }
        } catch {
            throw .init(error)
        }
    }
}

/// What several queries found, without its type, which packs of types make too much for the compiler to follow through an observation.
// Unchecked because the values are freshly built, and only used by the actor they're given to.
internal struct BuiltValues: @unchecked Sendable {
    fileprivate let values: Any
}

/// Holds a tuple of a pack's types, which can't be cast to and from `Any` directly without crashing the compiler.
private final class Box<Value> {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// What several queries found last time, so that they're only built again when that changes.
// Unchecked because it's only used by an observation's task, which runs once at a time.
private final class LatestRows: @unchecked Sendable {
    var rows: Any?
}

/// Fetches the rows for each query, and builds their values unless they're the same as last time.
private func fetchValues<each T>(_ queries: repeat Query<each T>, from store: Store, since latest: LatestRows) async -> LiveStep<BuiltValues> {
    let version = store.notifier.version
    let recorded = await store.readRecordingTables { reader in Box((repeat try reader.rows(each queries))) }
    return LiveStep(update: values(from: recorded.result, since: latest), next: (recorded.tables, version))
}

private func values<each T>(from result: Result<Box<(repeat FetchedRows<each T>)>, StoreError>, since latest: LatestRows) -> Result<BuiltValues?, StoreError> {
    let new: Box<(repeat FetchedRows<each T>)>
    switch result {
        case .success(let rows): new = rows
        case .failure(let error): return .failure(error)
    }
    if let old = latest.rows, areSame(old, new) { return .success(nil) }
    do {
        // the values are built here, rather than by the actor that merges them, so that it isn't kept waiting
        let values = BuiltValues(values: try build(new))
        // only once they could be built, so that values that couldn't are built again next time
        latest.rows = new
        return .success(values)
    } catch {
        return .failure(StoreError(error))
    }
}

private func build<each T>(_ rows: Box<(repeat FetchedRows<each T>)>) throws -> Box<(repeat Array<each T>)> {
    Box((repeat try (each rows.value).values()))
}

private func areSame<each T>(_ latest: Any, _ new: Box<(repeat FetchedRows<each T>)>) -> Bool {
    guard let old = latest as? Box<(repeat FetchedRows<each T>)> else { return false }
    var same = true
    for (old, new) in repeat (each old.value, each new.value) {
        if old.rows.update(to: new.rows) == false { same = false }
    }
    return same
}
