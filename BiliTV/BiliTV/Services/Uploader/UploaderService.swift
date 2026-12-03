import Foundation
import BiliKit

/// Data for the uploader page.
///
/// The agent that builds those screens owns this file: add the methods the screens need, implement
/// them in `RealUploaderService` with BiliKit, and serve `MockCatalog` data from `MockUploaderService` so the
/// screens work with `-useMocks`.
protocol UploaderService: Sendable {}

struct RealUploaderService: UploaderService {
    let client: BiliClient
}

struct MockUploaderService: UploaderService {}
