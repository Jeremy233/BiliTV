import Foundation
import BiliKit

/// Data for the search screens.
///
/// The agent that builds those screens owns this file: add the methods the screens need, implement
/// them in `RealSearchService` with BiliKit, and serve `MockCatalog` data from `MockSearchService` so the
/// screens work with `-useMocks`.
protocol SearchService: Sendable {}

struct RealSearchService: SearchService {
    let client: BiliClient
}

struct MockSearchService: SearchService {}
