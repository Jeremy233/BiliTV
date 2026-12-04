import Foundation
import BiliKit

/// Data for the live (直播) screens: the live home, the area pages and the live room.
protocol LiveService: Sendable {
    /// The live home's recommendations, 15 rooms a page; page 1 leads with the featured rooms.
    /// A later page may answer ``LiveError/loginRequired`` for a logged-out viewer.
    func recommended(page: Int) async throws -> LiveRoomPage
    /// Followed streamers who are live now. Needs login.
    func followed(page: Int) async throws -> LiveRoomPage
    /// Every parent area with its sub-areas, in the site's order.
    func areas() async throws -> [LiveArea]
    /// Rooms of a parent area (`areaID` 0: all of it) or of one sub-area. Refused by risk control
    /// (code -352) for logged-out viewers.
    func rooms(parentAreaID: Int, areaID: Int, page: Int) async throws -> LiveRoomPage
    /// Room detail and streamer. `id` may be a short id; ``LiveRoomInfo/roomID`` is the long one.
    func room(id: Int) async throws -> LiveRoomInfo
    /// Stream addresses for a quality (``LiveQuality/qn``); they expire after about an hour.
    func playInfo(roomID: Int, quality: Int) async throws -> LivePlayInfo
    /// Danmaku, super chats and room events. Reconnects by itself until the consumer stops; finishes
    /// with an error only when the room's danmaku server refuses it.
    func events(roomID: Int) -> AsyncThrowingStream<LiveEvent, Error>
}

struct RealLiveService: LiveService {
    let client: BiliClient

    func recommended(page: Int) async throws -> LiveRoomPage { try await client.liveRecommended(page: page) }
    func followed(page: Int) async throws -> LiveRoomPage { try await client.liveFollowed(page: page) }
    func areas() async throws -> [LiveArea] { try await client.liveAreas() }
    func rooms(parentAreaID: Int, areaID: Int, page: Int) async throws -> LiveRoomPage {
        try await client.liveRooms(parentAreaID: parentAreaID, areaID: areaID, page: page)
    }
    func room(id: Int) async throws -> LiveRoomInfo { try await client.liveRoom(id: id) }
    func playInfo(roomID: Int, quality: Int) async throws -> LivePlayInfo {
        try await client.livePlayInfo(roomID: roomID, quality: quality)
    }
    func events(roomID: Int) -> AsyncThrowingStream<LiveEvent, Error> { client.liveEvents(roomID: roomID) }
}

/// Offline live data from `MockCatalog` (see `MockLiveCatalog.swift`). Playback streams Apple's public
/// HLS sample. `-liveScenario <name>` makes a room misbehave the way live streams do, so recovery can
/// be tested: `badLine`, `badVariant`, `expired`, `stall`, `ends` (see ``MockLiveScenario``).
struct MockLiveService: LiveService {
    func recommended(page: Int) async throws -> LiveRoomPage {
        try await MockState.gate()
        return MockState.isEmpty ? LiveRoomPage(rooms: [], nextPage: nil) : try MockCatalog.liveRecommended(page: page)
    }

    func followed(page: Int) async throws -> LiveRoomPage {
        try await MockState.gate()
        if MockLiveScenario.shared.kind == .followedFails {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "an unexpected followed-list shape"))
        }
        return LiveRoomPage(rooms: MockState.isEmpty ? [] : MockCatalog.liveFollowed, nextPage: nil)
    }

    func areas() async throws -> [LiveArea] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.liveAreas
    }

    func rooms(parentAreaID: Int, areaID: Int, page: Int) async throws -> LiveRoomPage {
        try await MockState.gate()
        // As on the real service: risk control refuses area lists to logged-out viewers.
        if LaunchOptions.flag("-loggedOut") { throw BiliError.api(code: -352, message: "风控校验失败") }
        if MockState.isEmpty { return LiveRoomPage(rooms: [], nextPage: nil) }
        return MockCatalog.liveRooms(parentAreaID: parentAreaID, areaID: areaID, page: page)
    }

    func room(id: Int) async throws -> LiveRoomInfo {
        try await MockState.gate()
        return try MockCatalog.liveRoomInfo(id: id, offline: await MockLiveScenario.shared.isOffline(roomID: id))
    }

    func playInfo(roomID: Int, quality: Int) async throws -> LivePlayInfo {
        try await MockState.gate()
        return try await MockLiveScenario.shared.playInfo(roomID: roomID, quality: quality)
    }

    func events(roomID: Int) -> AsyncThrowingStream<LiveEvent, Error> { MockLiveEvents.stream(roomID: roomID) }
}
