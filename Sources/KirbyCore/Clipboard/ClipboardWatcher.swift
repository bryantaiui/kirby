import AppKit
import Foundation

// MARK: - Low-Overhead NSPasteboard changeCount Watcher
// Uses a coalesced DispatchSourceTimer (0.6s, 250ms leeway) and pauses during sleep.

final class ClipboardWatcher {
    private let pasteboard: NSPasteboard
    private let queue = DispatchQueue(label: "kirby.clipboard.watch", qos: .utility)
    private let stateLock = NSLock()
    private var timer: DispatchSourceTimer?
    private var lastChangeCount: Int
    private var ignoredChangeCounts: Set<Int> = []
    private var sleepObs: [NSObjectProtocol] = []
    private var isSleeping = false
    private var isRunning = false

    var onChange: ((CapturedClipboardPayload) -> Void)?

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        self.lastChangeCount = pasteboard.changeCount
    }

    deinit {
        stop()
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        stateLock.lock()
        lastChangeCount = pasteboard.changeCount
        stateLock.unlock()
        installSleepObservers()
        startTimer()
    }

    func stop() {
        isRunning = false
        stopTimer()
        removeSleepObservers()
    }

    /// Atomically ignore a changeCount written by Kirby itself so restoring history never re-captures.
    func ignoreNextChangeCount(_ count: Int) {
        stateLock.lock()
        ignoredChangeCounts.insert(count)
        lastChangeCount = count
        stateLock.unlock()
    }

    private func startTimer() {
        stopTimer()
        guard isRunning, !isSleeping else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(600), repeating: .milliseconds(600), leeway: .milliseconds(250))
        t.setEventHandler { [weak self] in
            self?.pollOnce()
        }
        t.resume()
        timer = t
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func pollOnce() {
        let current = pasteboard.changeCount
        stateLock.lock()
        if current == lastChangeCount {
            stateLock.unlock()
            return
        }
        lastChangeCount = current
        let ignored = ignoredChangeCounts.remove(current) != nil
        stateLock.unlock()
        if ignored { return }

        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunning else { return }
            let front = NSWorkspace.shared.frontmostApplication
            let sourceApp: (name: String?, bundleID: String?) = (front?.localizedName, front?.bundleIdentifier)
            guard let payload = ClipboardCapture.capture(from: self.pasteboard, sourceApp: sourceApp) else {
                return
            }
            self.onChange?(payload)
        }
    }

    private func installSleepObservers() {
        removeSleepObservers()
        let nc = NSWorkspace.shared.notificationCenter
        let sleepNames: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
        ]
        let wakeNames: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
        ]
        for name in sleepNames {
            sleepObs.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.isSleeping = true
                self?.stopTimer()
            })
        }
        for name in wakeNames {
            sleepObs.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.isSleeping = false
                self.startTimer()
            })
        }
    }

    private func removeSleepObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        for obs in sleepObs { nc.removeObserver(obs) }
        sleepObs.removeAll()
    }
}
