//
//  ChangeNotice.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Synchronization
import notify

/// Tells other stores when this one changes a file, and is told when they do.
///
/// Stores in this process are told directly. Other processes get a system notice, along with which process sent it last,
/// so that a process can ignore its own.
internal final class ChangeNotice: Sendable {

    /// This process.
    private static let sender = UInt64.random(in: 1 ... .max)

    private struct Listener {
        weak var notice: ChangeNotice?
    }
    /// The notices in this process that are listening, by name.
    private static let listeners = Mutex<Dictionary<String, Array<Listener>>>([:])

    private let name: String
    private let token = Mutex<Int32?>(nil)
    private let handler = Mutex<(@Sendable () -> Void)?>(nil)
    private let isStopped = Atomic(false)

    init(_ name: String) {
        self.name = name
    }

    deinit {
        if let token = token.withLock({ $0 }) { notify_cancel(token) }
    }

    /// Calls `handler` after anything else posts a notice.
    func listen(_ handler: @escaping @Sendable () -> Void) {
        token.withLock { token in
            guard token == nil, isStopped.load(ordering: .relaxed) == false else { return }
            self.handler.withLock { $0 = handler }
            ChangeNotice.listeners.withLock { listeners in
                listeners[name, default: []].removeAll { $0.notice == nil }
                listeners[name, default: []].append(Listener(notice: self))
            }
            var new: Int32 = 0
            let status = notify_register_dispatch(name, &new, .global()) { token in
                var lastSender: UInt64 = 0
                // this process's stores were told directly
                if notify_get_state(token, &lastSender) == NOTIFY_STATUS_OK, lastSender == ChangeNotice.sender { return }
                handler()
            }
            // without it, this process just finds out about other processes' changes later, when it makes one of its own
            if status == NOTIFY_STATUS_OK { token = new }
        }
    }

    /// Stops listening for good.
    func stop() {
        token.withLock { token in
            isStopped.store(true, ordering: .relaxed)
            handler.withLock { $0 = nil }
            if let token { notify_cancel(token) }
            token = nil
        }
    }

    /// Notices that are posted at about the same time can be combined, and ignored if this process posted the last one.
    /// So after this, check whether there are any other changes.
    func post() {
        token.withLock { token in
            if let token { notify_set_state(token, ChangeNotice.sender) }
            notify_post(name)
        }
        let others = ChangeNotice.listeners.withLock { listeners in (listeners[name] ?? []).compactMap(\.notice) }
        for other in others where other !== self {
            other.handler.withLock { $0 }?()
        }
    }
}
