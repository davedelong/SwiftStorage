//
//  LiveObservation.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import SQLiteSyntax

/// What a live observation found when it ran.
internal struct LiveStep<Update> {
    /// The new results, or nil if they're the same as the last ones.
    let update: Result<Update?, StoreError>
    /// When to run again: after a commit since `version` that changes any of `tables`. Nil if nothing would change the results.
    let next: (tables: Set<Name<Table>>, version: Int)?
}

/// Keeps an observable object up to date as the store changes, by running something again after each change that could affect it.
///
/// It belongs to the actor that owns the object, and stops when the object is deallocated (which deallocates this), or the actor is.
internal final class LiveObservation {

    private let notifier: StoreChangeNotifier
    // weak because it probably owns the object, which owns this
    private weak let owner: (any Actor)?
    private var task: Task<Void, Never>?

    init(_ store: Store, owner: isolated any Actor) {
        self.notifier = store.notifier
        self.owner = owner
    }

    deinit {
        task?.cancel()
    }

    /// Stops whatever it was running, and runs `run` instead, giving what it finds to `receiver` on the owner's actor.
    ///
    /// `run` is called by a task of its own, never more than once at a time, so it can keep what it needs between runs.
    func start<Receiver: AnyObject, Update>(for receiver: Receiver,
                                            run: @escaping @Sendable () async -> sending LiveStep<Update>,
                                            receive: @escaping (Receiver, sending Result<Update?, StoreError>) -> Void) {
        task?.cancel()
        let subscriber = LiveSubscriber(owner: owner, receiver: receiver, receive: receive)
        task = Task { [notifier] in
            while Task.isCancelled == false {
                guard let next = await Self.update(subscriber, using: run), next.tables.isEmpty == false else { return }
                await notifier.waitForChange(to: next.tables, after: next.version)
            }
        }
    }

    /// Returns when to run again, or nil if it shouldn't.
    // separate from the loop, so that it doesn't hold onto the results while it waits
    private static func update<Receiver, Update>(_ subscriber: LiveSubscriber<Receiver, Update>,
                                                 using run: @Sendable () async -> sending LiveStep<Update>) async -> (tables: Set<Name<Table>>, version: Int)? {
        let step = await run()
        let next = step.next
        return await subscriber.deliver(step.update) ? next : nil
    }
}

/// Gives an observable object what its observation finds, without keeping the object or its actor alive.
// Unchecked because neither the object nor `receive` are Sendable, but they're only used on the actor the object belongs to.
private final class LiveSubscriber<Receiver: AnyObject, Update>: @unchecked Sendable {

    private weak let owner: (any Actor)?
    private weak let receiver: Receiver?
    private let receive: (Receiver, sending Result<Update?, StoreError>) -> Void

    init(owner: (any Actor)?, receiver: Receiver, receive: @escaping (Receiver, sending Result<Update?, StoreError>) -> Void) {
        self.owner = owner
        self.receiver = receiver
        self.receive = receive
    }

    /// Returns whether the object wants more.
    func deliver(_ update: sending Result<Update?, StoreError>) async -> Bool {
        guard let owner else { return false }
        return await deliver(update, on: owner)
    }

    private func deliver(_ update: sending Result<Update?, StoreError>, on owner: isolated any Actor) -> Bool {
        // the object cancels the task on this actor, so one that isn't cancelled by now is still wanted
        guard Task.isCancelled == false, let receiver else { return false }
        receive(receiver, update)
        return true
    }
}
