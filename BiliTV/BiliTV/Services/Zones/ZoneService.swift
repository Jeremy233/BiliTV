import Foundation
import BiliKit

/// Data for the zone (分区) screens.
///
/// The agent that builds those screens owns this file: add the methods the screens need, implement
/// them in `RealZoneService` with BiliKit, and serve `MockCatalog` data from `MockZoneService` so the
/// screens work with `-useMocks`.
protocol ZoneService: Sendable {}

struct RealZoneService: ZoneService {
    let client: BiliClient
}

struct MockZoneService: ZoneService {}
