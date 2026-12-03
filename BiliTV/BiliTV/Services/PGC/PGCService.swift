import Foundation
import BiliKit

/// Data for the anime, film and TV (番剧影视) screens.
///
/// The agent that builds those screens owns this file: add the methods the screens need, implement
/// them in `RealPGCService` with BiliKit, and serve `MockCatalog` data from `MockPGCService` so the
/// screens work with `-useMocks`.
protocol PGCService: Sendable {}

struct RealPGCService: PGCService {
    let client: BiliClient
}

struct MockPGCService: PGCService {}
