//
//  StatementHooks.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Synchronization

/// The tracers and profilers registered with a store, which every one of its connections calls.
///
/// A connection checks for changes to them each time it's used, since only the thread using it can change what SQLite reports.
internal final class StatementHooks: Sendable {

    struct State {
        var tracers = Array<(id: StatementTracerID, trace: @Sendable (String) -> Void)>()
        var profilers = Array<(id: StatementProfilerID, profile: @Sendable (String, Duration) -> Void)>()
    }

    private let state = Mutex(State())
    /// Changes whenever they do, so connections can tell cheaply that they haven't.
    private let generation = Atomic(0)

    var currentGeneration: Int { generation.load(ordering: .acquiring) }
    var current: State { state.withLock { $0 } }

    func register(tracer: @escaping @Sendable (String) -> Void) -> StatementTracerID {
        let id = UUID()
        change { $0.tracers.append((id, tracer)) }
        return id
    }

    func register(profiler: @escaping @Sendable (String, Duration) -> Void) -> StatementProfilerID {
        let id = UUID()
        change { $0.profilers.append((id, profiler)) }
        return id
    }

    func unregister(_ id: UUID) {
        change { state in
            state.tracers.removeAll { $0.id == id }
            state.profilers.removeAll { $0.id == id }
        }
    }

    func removeAll() {
        change { $0 = State() }
    }

    private func change(_ body: (inout State) -> Void) {
        state.withLock { state in
            body(&state)
            generation.add(1, ordering: .releasing)
        }
    }
}
