//
//  LiveQuery.swift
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
public final class LiveQuery<T> {

    /// The latest results; empty until the first ones arrive.
    public private(set) var values: LiveValues<T>

    /// Whether the first results have arrived.
    public private(set) var isLoaded = false

    /// Why the last attempt to get results failed. `values` are the ones from before that.
    public private(set) var error: StoreError?

    @ObservationIgnored private let store: Store
    // weak because it probably owns this
    @ObservationIgnored private weak let owner: (any Actor)?
    @ObservationIgnored private var task: Task<Void, Never>?

    internal init(_ request: LiveRequest<T>, in store: Store, owner: isolated any Actor) {
        self.values = LiveValues(results: LiveResults(LiveRows(schema: store.schema)))
        self.store = store
        self.owner = owner
        start(request)
    }

    deinit {
        task?.cancel()
        values.results.isCurrent = false
    }

    private func start(_ request: LiveRequest<T>) {
        task?.cancel()
        let subscriber = LiveSubscriber(owner: owner, query: self)
        task = Task { [store] in
            await store.run(request, for: subscriber)
        }
    }

    fileprivate func receive(_ result: Result<LiveRows, StoreError>) {
        switch result {
            case .success(let rows):
                let old = values
                values = LiveValues(results: LiveResults(rows))
                old.results.isCurrent = false
                if isLoaded == false { isLoaded = true }
                if error != nil { error = nil }
            case .failure(let error):
                self.error = error
        }
    }
}

/// What a live query asks for.
internal struct LiveRequest<T>: Sendable {
    var filter: Filter<T>
    var sort = Array<Sort<T>>()
    var limit: Int?
    var offset = 0
}

/// Gives a query its results, without keeping the query or its actor alive.
// Unchecked because the query isn't Sendable, but it's only used by the actor it belongs to.
internal final class LiveSubscriber<T>: @unchecked Sendable {

    private weak let owner: (any Actor)?
    private weak let query: LiveQuery<T>?

    fileprivate init(owner: (any Actor)?, query: LiveQuery<T>) {
        self.owner = owner
        self.query = query
    }

    /// Returns whether the query wants more.
    func deliver(_ result: Result<LiveRows, StoreError>) async -> Bool {
        guard let owner else { return false }
        return await deliver(result, on: owner)
    }

    private func deliver(_ result: Result<LiveRows, StoreError>, on owner: isolated any Actor) -> Bool {
        // the query cancels the task on this actor, so one that isn't cancelled by now is still wanted
        guard Task.isCancelled == false, let query else { return false }
        query.receive(result)
        return true
    }
}
