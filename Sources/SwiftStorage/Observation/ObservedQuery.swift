//
//  ObservedQuery.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Observation

/// Values in a store that stay up to date as the store changes.
///
/// ```swift
/// let people = store.observe(Person.self, sort: { $0.lastName.ascending() }) { $0.isActive }
/// ```
///
/// It belongs to the actor that creates it, and updates there for as long as something holds onto it.
///
/// Its values are only built as they're used, so it suits long lists. To observe something built from several fetches,
/// use an `ObservedRequest` instead.
@Observable
public final class ObservedQuery<T> {

    /// The latest results; empty until the first ones arrive.
    public private(set) var values: ObservedValues<T>

    /// Whether the first results have arrived.
    public private(set) var isLoaded = false

    /// Why the last attempt to get results failed. `values` are the ones from before that.
    public private(set) var error: StoreError?

    /// Which values it finds, and in what order.
    ///
    /// If this changes, the old values stay until there are new ones.
    public var fetch: Fetch<T> {
        didSet { restart() }
    }

    /// Which values it finds.
    public var filter: Filter<T> {
        get { fetch.filter }
        set { fetch.filter = newValue }
    }

    /// What the values are sorted by.
    public var sort: Array<Sort<T>> {
        get { fetch.sort }
        set { fetch.sort = newValue }
    }

    /// The most values it finds, which must be at least 1; nil for no limit.
    public var limit: Int? {
        get { fetch.limit }
        set { if newValue != fetch.limit { fetch.limit = newValue } }
    }

    /// How many values it skips first.
    public var offset: Int {
        get { fetch.offset }
        set { if newValue != fetch.offset { fetch.offset = newValue } }
    }

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let observation: LiveObservation

    internal init(_ fetch: Fetch<T>, in store: Store, owner: isolated any Actor) {
        self.values = ObservedValues(results: LiveResults(LiveRows(.for(T.self), schema: store.schema)))
        self.fetch = fetch
        self.store = store
        self.observation = LiveObservation(store, owner: owner)
        restart()
    }

    deinit {
        values.results.retire()
    }

    /// Finds different values.
    ///
    /// ```swift
    /// people.setFilter { $0.lastName.hasPrefix(search) }
    /// ```
    public func setFilter(_ filter: (Matcher<T, T>) -> Filter<T>) {
        fetch.setFilter(filter)
    }

    /// Finds values whose Bool property is true.
    public func setFilter(_ filter: (Matcher<T, T>) -> Matcher<T, Bool>) {
        fetch.setFilter(filter)
    }

    /// Sorts the values differently.
    ///
    /// ```swift
    /// people.setSort { $0.lastName.ascending(); $0.age.descending() }
    /// ```
    public func setSort(@SortBuilder<T> _ sort: (Matcher<T, T>) -> Array<Sort<T>>) {
        fetch.setSort(sort)
    }

    private func restart() {
        let runner = LiveQueryRunner(store, fetch: fetch, latest: isLoaded ? values.results.rows : nil)
        observation.start(for: self, run: { await runner.run() }, receive: { query, result in query.receive(result) })
    }

    /// Receives new results, or nil if they're the same as the ones it has.
    fileprivate func receive(_ result: Result<LiveRows?, StoreError>) {
        switch result {
            case .success(let rows):
                if let rows {
                    let old = values
                    values = ObservedValues(results: LiveResults(rows))
                    old.results.retire()
                }
                if isLoaded == false { isLoaded = true }
                if error != nil { error = nil }
            case .failure(let error):
                self.error = error
        }
    }
}
