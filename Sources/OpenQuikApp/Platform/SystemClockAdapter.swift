import Foundation
import os
import OpenQuikCore

private final class DispatchTimerToken: CancellableToken, Sendable {
    private let timer: OSAllocatedUnfairLock<DispatchSourceTimer?>

    init(timer: DispatchSourceTimer) {
        self.timer = OSAllocatedUnfairLock(initialState: timer)
    }

    func cancel() {
        let toCancel = timer.withLock { t -> DispatchSourceTimer? in
            let current = t
            t = nil
            return current
        }
        toCancel?.cancel()
    }

    deinit {
        cancel()
    }
}

private final class DispatchWorkItemToken: CancellableToken, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)
    private let workItem: DispatchWorkItem

    init(workItem: DispatchWorkItem) {
        self.workItem = workItem
    }

    func cancel() {
        let shouldCancel = lock.withLock { cancelled -> Bool in
            if cancelled { return false }
            cancelled = true
            return true
        }
        if shouldCancel {
            workItem.cancel()
        }
    }
}

public final class SystemClockAdapter: ClockAdapter, Sendable {
    private let timerQueue = DispatchQueue(
        label: "\(AppBranding.bundleIdentifier).renderTimer",
        qos: .userInteractive
    )
    private let debounceQueue = DispatchQueue(
        label: "\(AppBranding.bundleIdentifier).debounce",
        qos: .utility
    )

    public init() {}

    public var now: TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    public func wallClockNow() -> TimeInterval {
        Date().timeIntervalSince1970
    }

    public func sleep(milliseconds: Int) async {
        guard milliseconds > 0 else { return }
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    public func scheduleRepeating(
        intervalMilliseconds: Int,
        action: @escaping @Sendable () -> Void
    ) -> any CancellableToken {
        let ms = max(1, intervalMilliseconds)
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: timerQueue)
        timer.schedule(
            deadline: .now() + .milliseconds(ms),
            repeating: .milliseconds(ms),
            leeway: .milliseconds(1)
        )
        timer.setEventHandler(handler: action)
        timer.resume()
        return DispatchTimerToken(timer: timer)
    }

    public func scheduleOnce(
        delayMilliseconds: Int,
        action: @escaping @Sendable () -> Void
    ) -> any CancellableToken {
        let workItem = DispatchWorkItem(block: action)
        debounceQueue.asyncAfter(
            deadline: .now() + .milliseconds(max(0, delayMilliseconds)),
            execute: workItem
        )
        return DispatchWorkItemToken(workItem: workItem)
    }
}
