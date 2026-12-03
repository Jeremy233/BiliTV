import Foundation
import BiliKit

/// Data for the live (直播) screens.
///
/// The agent that builds those screens owns this file: add the methods the screens need, implement
/// them in `RealLiveService` with BiliKit, and serve `MockCatalog` data from `MockLiveService` so the
/// screens work with `-useMocks`.
protocol LiveService: Sendable {}

struct RealLiveService: LiveService {
    let client: BiliClient
}

struct MockLiveService: LiveService {}
