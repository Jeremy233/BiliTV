import Foundation
import BiliKit

/// Data for the popular (热门) screens.
///
/// The agent that builds those screens owns this file: add the methods the screens need, implement
/// them in `RealPopularService` with BiliKit, and serve `MockCatalog` data from `MockPopularService` so the
/// screens work with `-useMocks`.
protocol PopularService: Sendable {}

struct RealPopularService: PopularService {
    let client: BiliClient
}

struct MockPopularService: PopularService {}
