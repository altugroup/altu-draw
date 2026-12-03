// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Time for the engine. Wherever the TypeScript calls `setTimeout`,
/// `clearTimeout`, `performance.now()` or `Date.now()`, the Swift engine asks
/// its clock, so tests and the logic vectors run on a virtual one
/// (fixtures/logic/README.md § Time). Times are milliseconds.
public protocol EngineClock: AnyObject {
    var now: Double { get }
    /// Run `run` after `ms`. Returns a handle for `clearTimeout`.
    func setTimeout(_ ms: Double, _ run: @escaping () -> Void) -> Int
    func clearTimeout(_ handle: Int)
}

/// The real clock: monotonic time, timers on the main queue.
public final class SystemClock: EngineClock {
    private var nextId = 1
    private var timers: [Int: DispatchWorkItem] = [:]
    private let start = ProcessInfo.processInfo.systemUptime

    public init() {}

    public var now: Double { (ProcessInfo.processInfo.systemUptime - start) * 1000 }

    public func setTimeout(_ ms: Double, _ run: @escaping () -> Void) -> Int {
        let id = nextId
        nextId += 1
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.timers.removeValue(forKey: id) != nil else { return }
            run()
        }
        timers[id] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, ms) / 1000, execute: item)
        return id
    }

    public func clearTimeout(_ handle: Int) {
        timers.removeValue(forKey: handle)?.cancel()
    }
}

/// A clock driven by `advance`: timers fire in time order (ties: the order
/// they were set), at their exact due time. Twin of `VirtualClock` in
/// web/src/test/logic/harness.ts.
public final class VirtualClock: EngineClock {
    public private(set) var now: Double
    private var timers: [(at: Double, id: Int, run: () -> Void)] = []
    private var nextId = 1

    public init(start: Double = 0) {
        now = start
    }

    public func setTimeout(_ ms: Double, _ run: @escaping () -> Void) -> Int {
        let id = nextId
        nextId += 1
        timers.append((now + max(0, ms), id, run))
        return id
    }

    public func clearTimeout(_ handle: Int) {
        timers.removeAll { $0.id == handle }
    }

    public var pending: Int { timers.count }

    /// Move time forward by `ms`, firing every timer that comes due.
    public func advance(_ ms: Double) {
        let end = now + ms
        while true {
            var next: Int?
            for (index, timer) in timers.enumerated() where timer.at <= end {
                if let best = next {
                    if timer.at < timers[best].at || (timer.at == timers[best].at && timer.id < timers[best].id) { next = index }
                } else {
                    next = index
                }
            }
            guard let index = next else { break }
            let timer = timers.remove(at: index)
            now = timer.at
            timer.run()
        }
        now = end
    }
}
