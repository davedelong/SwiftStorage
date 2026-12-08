//
//  Fetched.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import SwiftStorage
import SwiftUI

extension EnvironmentValues {

    /// The store that `@Fetched` properties use.
    ///
    /// ```swift
    /// ContentView().environment(\.store, store)
    /// ```
    @Entry public var store: Store?
}

/// Values from the store in a view's environment, which update the view when they change.
///
/// ```swift
/// struct PeopleList: View {
///     @Fetched(sort: { $0.lastName.ascending() }, where: { $0.isActive }) var people: ObservedQuery<Person>
///
///     var body: some View {
///         List {
///             ForEach(people) { person in Text(person.lastName) }
///         }
///     }
/// }
/// ```
///
/// To use something the view is given, make it in the view's initializer:
///
/// ```swift
/// init(team: Team) {
///     _people = Fetched { $0.team.id == team.id }
/// }
/// ```
///
/// The view can also change the query itself, such as with `people.limit`. That lasts until it's given something different.
@MainActor
@propertyWrapper
public struct Fetched<T>: @MainActor DynamicProperty {

    @Environment(\.store) private var store
    @State private var storage = Storage()
    private let request: ObservedRequest<T>

    /// Every stored value, or as many of them as asked for.
    public init(@SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] }, limit: Int? = nil, offset: Int = 0) {
        self.request = ObservedRequest(sort: sort, limit: limit, offset: offset)
    }

    /// The stored values that `filter` matches.
    public init(@SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] }, limit: Int? = nil, offset: Int = 0,
                where filter: (Matcher<T, T>) -> Filter<T>) {
        self.request = ObservedRequest(filter: Filter(filter), sort: sort, limit: limit, offset: offset)
    }

    /// The stored values whose Bool property is true.
    public init(@SortBuilder<T> sort: (Matcher<T, T>) -> Array<Sort<T>> = { _ in [] }, limit: Int? = nil, offset: Int = 0,
                where filter: (Matcher<T, T>) -> Matcher<T, Bool>) {
        self.request = ObservedRequest(filter: Filter { Filter(filter($0)) }, sort: sort, limit: limit, offset: offset)
    }

    /// The stored values that `filter` matches.
    public init(matching filter: Filter<T>, sort: Array<Sort<T>> = [], limit: Int? = nil, offset: Int = 0) {
        self.request = ObservedRequest(filter: filter, sort: sort, limit: limit, offset: offset)
    }

    public var wrappedValue: ObservedQuery<T> {
        guard let query = storage.query else { fatalError("@Fetched can only be used in a view's body") }
        return query
    }

    /// Called by SwiftUI before it uses the view's body.
    public func update() {
        guard let store else { fatalError("@Fetched needs a store. Use .environment(\\.store, store) to give it one") }
        storage.update(request, in: store)
    }

    /// Lasts as long as the view does.
    @MainActor
    private final class Storage {

        private(set) var query: ObservedQuery<T>?
        private weak var store: Store?
        private var identity: ObservedRequestIdentity?

        func update(_ request: ObservedRequest<T>, in store: Store) {
            let newIdentity = request.identity(in: store)
            if let query, store === self.store {
                // the view was given something different
                guard newIdentity != identity else { return }
                query.filter = request.filter
                query.sort = request.sort
                query.limit = request.limit
                query.offset = request.offset
            } else {
                query = store.observe(T.self, matching: request.filter, sort: request.sort, limit: request.limit, offset: request.offset)
            }
            self.store = store
            self.identity = newIdentity
        }
    }
}
