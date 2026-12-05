import Foundation
import Observation

/// What the user searched for, newest first, at most 12 words. Kept on the device in
/// `UserDefaults`; under `-useMocks` it starts from a fixed list and is not saved, so every
/// launch looks the same.
@MainActor @Observable
final class SearchHistory {
    static let limit = 12
    private static let key = "search.history"

    private(set) var words: [String]
    @ObservationIgnored private let defaults: UserDefaults?

    init() {
        if LaunchOptions.useMocks {
            defaults = nil
            words = MockState.isEmpty ? [] : MockCatalog.searchHistorySeed
        } else {
            defaults = .standard
            words = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        }
    }

    /// Moves `word` to the front.
    func record(_ word: String) {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, words.first != word else { return }
        words.removeAll { $0 == word }
        words.insert(word, at: 0)
        words = Array(words.prefix(Self.limit))
        defaults?.set(words, forKey: Self.key)
    }

    func clear() {
        words = []
        defaults?.removeObject(forKey: Self.key)
    }
}
