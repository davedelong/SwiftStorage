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
@Observable
public final class ObservedQuery<T> {

    /// The latest results; empty until the first ones arrive.
    public private(set) var values: ObservedValues<T>

    /// Whether the first results have arrived.
    public private(set) var isLoaded = false

    /// Why the last attempt to get results failed. `values` are the ones from before that.
    public private(set) var error: StoreError?

    /// Which values it finds.
    ///
    /// Like the other things that can be changed about a query, its old values stay until it has new ones.
    public var filter: Filter<T> {
        didSet { restart() }
    }

    /// What the values are sorted by.
    public var sort: Array<Sort<T>> {
        didSet { restart() }
    }

    /// The most values it finds; nil for no limit.
    public var limit: Int? {
        didSet { if limit != oldValue { restart() } }
    }

    /// How many values it skips first.
    public var offset: Int {
        didSet { if offset != oldValue { restart() } }
    }

    @ObservationIgnored private let store: Store
    // weak because it probably owns this
    @ObservationIgnored private weak let owner: (any Actor)?
    @ObservationIgnored private var task: Task<Void, Never>?

    internal init(_ request: ObservedRequest<T>, in store: Store, owner: isolated any Actor) {
        self.values = ObservedValues(results: LiveResults(LiveRows(.for(T.self), schema: store.schema)))
        self.filter = request.filter
        self.sort = request.sort
        self.limit = request.limit
        self.offset = request.offset
        self.store = store
        self.owner = owner
        restart()
    }

    deinit {
        task?.cancel()
        values.results.retire()
    }

    /// Finds different values.
    ///
    /// ```swift
    /// people.setFilter { $0.lastName.hasPrefix(search) }
    /// ```
    public func setFilter(_ filter: (Matcher<T, T>) -> Filter<T>) {
        self.filter = Filter(filter)
    }

    /// Finds values whose Bool property is true.
    public func setFilter(_ filter: (Matcher<T, T>) -> Matcher<T, Bool>) {
        self.filter = Filter { Filter(filter($0)) }
    }

    /// Sorts the values differently.
    ///
    /// ```swift
    /// people.setSort { $0.lastName.ascending(); $0.age.descending() }
    /// ```
    public func setSort(@SortBuilder<T> _ sort: (Matcher<T, T>) -> Array<Sort<T>>) {
        self.sort = Sort.sorts(sort)
    }

    private func restart() {
        precondition(limit ?? 0 >= 0, "A limit can't be negative")
        precondition(offset >= 0, "An offset can't be negative")

        task?.cancel()
        let request = ObservedRequest(filter: filter, sort: sort, limit: limit, offset: offset)
        let subscriber = ObservedQuerySubscriber(owner: owner, query: self, latest: isLoaded ? values.results.rows : nil)
        task = Task { [store] in
            await store.run(request, for: subscriber)
        }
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

/// What a live query asks for.
package struct ObservedRequest<T>: Sendable {
    package var filter: Filter<T>
    package var sort: Array<Sort<T>>
    package var limit: Int?
    package var offset: Int

    package init(filter: Filter<T>, sort: Array<Sort<T>>, limit: Int?, offset: Int) {
        self.filter = filter
        self.sort = sort
        self.limit = limit
        self.offset = offset
    }

    /// Asks for everything if there's no filter.
    package init(filter: Filter<T>? = nil, sort: (Matcher<T, T>) -> Array<Sort<T>>, limit: Int?, offset: Int) {
        self.init(filter: filter ?? Filter(and: []), sort: Sort.sorts(sort), limit: limit, offset: offset)
    }

    /// Equal for requests that find the same values in `store`.
    ///
    /// Requests that use Swift functions aren't equal unless they're copies of each other.
    package func identity(in store: Store) -> ObservedRequestIdentity {
        do {
            let select = try store.idSelect(filter, sort: sort, limit: limit, offset: offset)
            return ObservedRequestIdentity(sql: select.sql, bindings: select.bindings)
        } catch {
            return ObservedRequestIdentity(sql: "\(error)", bindings: [])
        }
    }
}

package struct ObservedRequestIdentity: Equatable, Sendable {
    fileprivate let sql: String
    fileprivate let bindings: Array<SQLiteValue>
}

/// Gives a query its results, without keeping the query or its actor alive.
// Unchecked because the query isn't Sendable, but it's only used by the actor it belongs to,
// and `latest` is only used by the task that delivers results.
internal final class ObservedQuerySubscriber<T>: @unchecked Sendable {

    private weak let owner: (any Actor)?
    private weak let query: ObservedQuery<T>?
    /// The query's results.
    private weak var latest: LiveRows?

    fileprivate init(owner: (any Actor)?, query: ObservedQuery<T>, latest: LiveRows?) {
        self.latest = latest
        self.owner = owner
        self.query = query
    }

    /// Returns whether the query wants more.
    func deliver(_ result: Result<LiveRows, StoreError>) async -> Bool {
        var new = result.map { Optional($0) }
        if case .success(let rows) = result {
            if latest?.update(to: rows) == true {
                new = .success(nil)
            } else {
                latest = rows
            }
        }
        guard let owner else { return false }
        return await deliver(new, on: owner)
    }

    private func deliver(_ result: Result<LiveRows?, StoreError>, on owner: isolated any Actor) -> Bool {
        // the query cancels the task on this actor, so one that isn't cancelled by now is still wanted
        guard Task.isCancelled == false, let query else { return false }
        query.receive(result)
        return true
    }
}
