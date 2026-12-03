import Foundation
import BiliKit

/// Data for the home screen.
///
/// The agent that builds those screens owns this file: add the methods the screens need, implement
/// them in `RealHomeService` with BiliKit, and serve `MockCatalog` data from `MockHomeService` so the
/// screens work with `-useMocks`.
protocol HomeService: Sendable {}

struct RealHomeService: HomeService {
    let client: BiliClient
}

struct MockHomeService: HomeService {}
