import Foundation
import BiliKit

/// Data for history, watch later, favourites and the following list.
///
/// The agent that builds those screens owns this file: add the methods the screens need, implement
/// them in `RealLibraryService` with BiliKit, and serve `MockCatalog` data from `MockLibraryService` so the
/// screens work with `-useMocks`.
protocol LibraryService: Sendable {}

struct RealLibraryService: LibraryService {
    let client: BiliClient
}

struct MockLibraryService: LibraryService {}
