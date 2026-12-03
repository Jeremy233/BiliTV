import Foundation
import BiliKit

/// Data for the following (动态) screens.
///
/// The agent that builds those screens owns this file: add the methods the screens need, implement
/// them in `RealFollowingService` with BiliKit, and serve `MockCatalog` data from `MockFollowingService` so the
/// screens work with `-useMocks`.
protocol FollowingService: Sendable {}

struct RealFollowingService: FollowingService {
    let client: BiliClient
}

struct MockFollowingService: FollowingService {}
