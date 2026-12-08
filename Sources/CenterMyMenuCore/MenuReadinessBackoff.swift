import Foundation

/// Unavailable roots have a delay cap, not an attempt cap. Sparse successful
/// roots get one bounded settling window. The owner resets on context changes.
public struct MenuReadinessBackoff {
    private static let sparseRetryInterval: TimeInterval = 0.25
    private static let sparseSettlingDuration: TimeInterval = 2

    private let initialDelay: TimeInterval
    private let maximumDelay: TimeInterval
    private var nextDelay: TimeInterval
    private var sparseDeadline: TimeInterval?
    private var sparseSettled = false
    /// Applies only to the currently requested sparse retry, never to failures.
    public private(set) var retryDeadline: TimeInterval?

    public init(initialDelay: TimeInterval = 0.25, maximumDelay: TimeInterval = 0.5) {
        precondition(initialDelay.isFinite && initialDelay > 0)
        precondition(maximumDelay.isFinite && maximumDelay >= initialDelay)
        self.initialDelay = initialDelay
        self.maximumDelay = maximumDelay
        self.nextDelay = initialDelay
    }

    public mutating func reset() {
        nextDelay = initialDelay
        sparseDeadline = nil
        sparseSettled = false
        retryDeadline = nil
    }

    public mutating func delay(after batch: MenuBatch,
                               now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval? {
        retryDeadline = nil
        if batch.status == .ok {
            let headings = batch.entries.filter { !$0.isSeparator }
            let appleCount = headings.filter {
                MenuMapping.title($0.title, isTopLevel: true) == ""
            }.count
            if headings.count <= 2, appleCount == 1 {
                nextDelay = initialDelay
                guard !sparseSettled else { return nil }
                let deadline = sparseDeadline ?? (now + Self.sparseSettlingDuration)
                sparseDeadline = deadline
                guard now < deadline else {
                    sparseSettled = true
                    return nil
                }
                retryDeadline = deadline
                return Self.sparseRetryInterval
            }
        }
        let retry: Bool
        switch batch.status {
        case .empty, .unavailable, .timedOut:
            retry = true
        case .ok, .truncated:
            // A nonempty safety-limited menu is usable; rereading it indefinitely
            // cannot remove its safety limit. An empty root is not ready yet.
            retry = batch.entries.isEmpty
        case .loading, .permissionRequired, .uiTestData:
            retry = false
        }
        guard retry else {
            nextDelay = initialDelay
            if sparseDeadline != nil, batch.status == .ok || batch.status == .truncated {
                sparseSettled = true
            }
            return nil
        }
        let delay = nextDelay
        nextDelay = min(maximumDelay, delay * 2)
        return delay
    }
}
