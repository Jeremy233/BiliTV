import Foundation
import BiliKit

/// Data for 历史记录, 稍后再看 and 收藏夹. Everything needs login: logged out, the real service and
/// the mock throw `BiliError.api(code: -101)` (`isNotLoggedIn`). The removals are write requests;
/// against the real service they are unverified.
protocol LibraryService: Sendable {
    /// One page of the watch history, newest first. Entries the TV cannot open (专栏, 课程) are left out.
    func history(_ filter: HistoryFilter, after cursor: HistoryEntryCursor?) async throws -> HistoryEntryPage
    func removeFromHistory(_ entry: HistoryEntry) async throws
    /// Clears the whole history, on every device.
    func clearHistory() async throws

    /// The watch-later list, most recently added first.
    func watchLater() async throws -> [LibraryVideo]
    func removeFromWatchLater(_ video: LibraryVideo) async throws
    /// Removes the videos watched to the end.
    func clearWatchedFromWatchLater() async throws

    /// The folders the user created, and the folders and 合集 they subscribed to.
    func favFolders() async throws -> LibraryFolderLists
    /// One page of a folder or a subscribed 合集. `order` applies to folders; a 合集 keeps its own order.
    func videos(in folder: FavFolderCard, order: FavOrder, page: Int) async throws -> LibraryVideoPage
    /// Takes a video out of one of the user's own folders.
    func remove(_ video: LibraryVideo, from folder: FavFolderCard) async throws
}

struct LibraryFolderLists: Sendable {
    var created: [FavFolderCard]
    var subscribed: [FavFolderCard]

    /// `card` with another video count.
    static func recounted(_ card: FavFolderCard, _ count: Int) -> FavFolderCard {
        FavFolderCard(folder: FavFolder(id: card.folder.id, title: card.folder.title, mediaCount: count), cover: card.cover,
                      ownerName: card.ownerName, ownerMID: card.ownerMID, isPrivate: card.isPrivate, collection: card.collection)
    }
}

private extension HistoryEntry {
    /// Videos, episodes and live rooms play on the TV; articles and courses do not.
    var opensOnTV: Bool {
        if case .other = target { return false }
        return true
    }
}

struct RealLibraryService: LibraryService {
    let client: BiliClient

    func history(_ filter: HistoryFilter, after cursor: HistoryEntryCursor?) async throws -> HistoryEntryPage {
        let page = try await client.historyEntries(filter, after: cursor)
        return HistoryEntryPage(entries: page.entries.filter(\.opensOnTV), next: page.next)
    }

    func removeFromHistory(_ entry: HistoryEntry) async throws { try await client.deleteHistory(entry) }

    func clearHistory() async throws { try await client.clearHistory() }

    func watchLater() async throws -> [LibraryVideo] { try await client.watchLaterVideos() }

    func removeFromWatchLater(_ video: LibraryVideo) async throws { try await client.removeFromWatchLater(aid: video.aid) }

    func clearWatchedFromWatchLater() async throws { try await client.removeWatchedFromWatchLater() }

    func favFolders() async throws -> LibraryFolderLists {
        // The account's id comes from the login cookie, and the two lists load side by side: one
        // round trip of waiting where there were three.
        guard let mid = await client.storedMID() else { throw BiliError.api(code: -101, message: "账号未登录") }
        let client = self.client
        async let created = allFolders { try await client.createdFavFolders(mid: mid, page: $0, pageSize: 50) }
        async let subscribed = allFolders { try await client.subscribedFavFolders(mid: mid, page: $0, pageSize: 50) }
        return LibraryFolderLists(created: try await created, subscribed: try await subscribed)
    }

    /// Up to five pages: enough for anyone's folders without stalling on a runaway list.
    private func allFolders(_ load: (Int) async throws -> FavFolderPage) async throws -> [FavFolderCard] {
        var folders: [FavFolderCard] = []
        var page: Int? = 1
        while let current = page, current <= 5 {
            let result = try await load(current)
            folders += result.folders
            page = result.nextPage
        }
        return folders
    }

    func videos(in folder: FavFolderCard, order: FavOrder, page: Int) async throws -> LibraryVideoPage {
        guard let collection = folder.collection else {
            return try await client.favFolderEntries(folderID: folder.id, order: order, page: page)
        }
        // A 合集 cannot be edited from here, so its videos need no aid.
        let result = try await client.collectionVideos(collection, page: page)
        return LibraryVideoPage(videos: result.cards.map { LibraryVideo(aid: 0, card: $0) }, nextPage: result.nextPage)
    }

    func remove(_ video: LibraryVideo, from folder: FavFolderCard) async throws {
        try await client.setFavourite(aid: video.aid, add: [], remove: [folder.id])
    }
}

/// Offline library for `-useMocks`, served from `MockCatalog` (see `LibraryMocks.swift`). Removals
/// last until the app quits. Signed out (`-loggedOut`) every call answers -101, like the real service.
actor MockLibraryService: LibraryService {
    private var historyEntries = MockCatalog.libraryHistory()
    private var watchLaterVideos = MockCatalog.libraryWatchLater
    private var createdFolders = MockCatalog.libraryCreatedFolders
    private var folderVideos = MockCatalog.libraryFolderVideos
    /// Where each history cursor handed out continues (its fields are BiliKit's own).
    private var historyOffsets: [HistoryEntryCursor: Int] = [:]

    private static let historyPageSize = 12
    private static let folderPageSize = 20

    /// Every load: the `-state` gate, then the login check.
    private func gate() async throws {
        try await MockState.gate()
        try requireLogin()
    }

    private func requireLogin() throws {
        guard MockAuthService.isSignedIn else { throw BiliError.api(code: -101, message: "账号未登录") }
    }

    /// Writes take a moment, as they would over the network.
    private func write() async throws {
        try requireLogin()
        try await Task.sleep(for: .milliseconds(150))
    }

    func history(_ filter: HistoryFilter, after cursor: HistoryEntryCursor?) async throws -> HistoryEntryPage {
        try await gate()
        guard !MockState.isEmpty else { return HistoryEntryPage(entries: [], next: nil) }
        let matching = historyEntries.filter { entry in
            switch (filter, entry.target) {
            case (.all, _), (.video, .video), (.bangumi, .episode), (.live, .liveRoom): true
            default: false
            }
        }
        let start = min(cursor.flatMap { historyOffsets[$0] } ?? 0, matching.count)
        let end = min(matching.count, start + Self.historyPageSize)
        var next: HistoryEntryCursor?
        if end < matching.count {
            next = HistoryEntryCursor(max: end, viewAt: 0, business: "")
            historyOffsets[next!] = end
        }
        return HistoryEntryPage(entries: Array(matching[start..<end]), next: next)
    }

    func removeFromHistory(_ entry: HistoryEntry) async throws {
        try await write()
        historyEntries.removeAll { $0.id == entry.id }
    }

    func clearHistory() async throws {
        try await write()
        historyEntries = []
    }

    func watchLater() async throws -> [LibraryVideo] {
        try await gate()
        return MockState.isEmpty ? [] : watchLaterVideos
    }

    func removeFromWatchLater(_ video: LibraryVideo) async throws {
        try await write()
        watchLaterVideos.removeAll { $0.aid == video.aid }
    }

    func clearWatchedFromWatchLater() async throws {
        try await write()
        watchLaterVideos.removeAll { $0.card.progress == -1 }
    }

    func favFolders() async throws -> LibraryFolderLists {
        try await gate()
        guard !MockState.isEmpty else { return LibraryFolderLists(created: [], subscribed: []) }
        return LibraryFolderLists(created: createdFolders, subscribed: MockCatalog.librarySubscribedFolders)
    }

    func videos(in folder: FavFolderCard, order: FavOrder, page: Int) async throws -> LibraryVideoPage {
        try await gate()
        var videos = folderVideos[folder.id] ?? []
        if folder.collection == nil {
            switch order {
            case .recentlyAdded: break
            case .mostPlayed: videos.sort { MockCatalog.libraryPlays($0.card) > MockCatalog.libraryPlays($1.card) }
            case .newest: videos.sort { ($0.card.published ?? .distantPast) > ($1.card.published ?? .distantPast) }
            }
        }
        let start = min((page - 1) * Self.folderPageSize, videos.count)
        let end = min(videos.count, start + Self.folderPageSize)
        return LibraryVideoPage(videos: Array(videos[start..<end]), nextPage: end < videos.count ? page + 1 : nil)
    }

    func remove(_ video: LibraryVideo, from folder: FavFolderCard) async throws {
        try await write()
        folderVideos[folder.id]?.removeAll { $0.aid == video.aid }
        let count = folderVideos[folder.id]?.count ?? 0
        createdFolders = createdFolders.map { $0.id == folder.id ? LibraryFolderLists.recounted($0, count) : $0 }
    }
}
