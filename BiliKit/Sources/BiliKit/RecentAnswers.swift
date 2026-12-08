import Foundation

/// Shares one request between callers that ask for the same thing within a few seconds of each
/// other. The player's 字幕, 章节 and resume point and its 人像防挡 both read `x/player/wbi/v2` for a
/// part as it starts; the detail page and the player it opens both read the video's details.
///
/// A caller that comes while the request is out waits for it rather than sending another. An answer
/// is kept for `lifetime`, a failure not at all; only the newest `capacity` keys are kept.
actor RecentAnswers<Value: Sendable> {
    private struct Entry {
        let task: Task<Value, any Error>
        let started: ContinuousClock.Instant
    }

    private let lifetime: Duration
    private let capacity: Int
    private var entries: [String: Entry] = [:]

    init(lifetime: Duration, capacity: Int = 8) {
        self.lifetime = lifetime
        self.capacity = capacity
    }

    func value(for key: String, fetch: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let now = ContinuousClock.now
        entries = entries.filter { now - $0.value.started < lifetime }
        if let entry = entries[key] { return try await entry.task.value }
        if entries.count >= capacity, let oldest = entries.min(by: { $0.value.started < $1.value.started })?.key {
            entries[oldest] = nil
        }
        let task = Task { try await fetch() }
        entries[key] = Entry(task: task, started: now)
        do {
            return try await task.value
        } catch {
            if entries[key]?.task == task { entries[key] = nil }
            throw error
        }
    }
}
