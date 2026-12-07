import Foundation

/// A section of 首页. 设置 › 首页 chooses which ones show and in what order (`HomeLayout`).
enum HomeSection: String, CaseIterable, Codable, Identifiable, Hashable {
    case resume, following, watchLater, live, recommended

    var id: String { rawValue }

    var title: String {
        switch self {
        case .resume: "继续观看"
        case .following: "关注更新"
        case .watchLater: "稍后再看"
        case .live: "正在直播"
        case .recommended: "为你推荐"
        }
    }

    /// Needs an account: signed out, only 为你推荐 shows.
    var needsAccount: Bool { self != .recommended }

    /// Can be the first row, under the hero: a row of videos. 正在直播 is a row of avatars, so the
    /// first row is the next section after it.
    var canLead: Bool { self != .live }
}

/// The sections of 首页 in their order, each on or off. The first section shown leads the page, with
/// the hero over it; the others follow as rows. 为你推荐 as the last section is the grid that goes on
/// and on; anywhere else it is a row like the others.
struct HomeLayout: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        var section: HomeSection
        var isOn: Bool
        var id: HomeSection { section }
    }

    private(set) var entries: [Entry]

    /// The page as it was before it could be changed.
    static let standard = HomeLayout(entries: HomeSection.allCases.map { Entry(section: $0, isOn: true) })

    /// The sections that show, in order.
    var sections: [HomeSection] { entries.filter(\.isOn).map(\.section) }

    /// Turns `section` on or off. The last section on stays on: a page with nothing on it is no page.
    /// Returns whether it changed.
    @discardableResult
    mutating func toggle(_ section: HomeSection) -> Bool {
        guard let index = entries.firstIndex(where: { $0.section == section }) else { return false }
        if entries[index].isOn, sections.count == 1 { return false }
        entries[index].isOn.toggle()
        return true
    }

    /// Moves `section` one place up (`-1`) or down (`1`). Returns whether it moved.
    @discardableResult
    mutating func move(_ section: HomeSection, by offset: Int) -> Bool {
        guard let index = entries.firstIndex(where: { $0.section == section }),
              entries.indices.contains(index + offset) else { return false }
        entries.swapAt(index, index + offset)
        return true
    }

    // MARK: Storing

    private init(entries: [Entry]) { self.entries = entries }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(entries: Self.complete(try container.decode([Entry].self, forKey: .entries)))
    }

    /// `-homeLayout <spec>` (tests and screenshots): the sections in order, separated by commas, `~`
    /// before one that is off: `following,resume,~watchLater,live,recommended`. Sections it leaves out
    /// come after, on. `default` is the standard layout.
    init?(spec: String) {
        if spec == "default" { self = .standard; return }
        var entries: [Entry] = []
        for part in spec.split(separator: ",") {
            let isOn = !part.hasPrefix("~")
            guard let section = HomeSection(rawValue: String(isOn ? part : part.dropFirst())),
                  !entries.contains(where: { $0.section == section }) else { return nil }
            entries.append(Entry(section: section, isOn: isOn))
        }
        self.init(entries: Self.complete(entries))
        if sections.isEmpty { return nil }
    }

    /// Every section once: stored ones in their order, any new section after them, on.
    private static func complete(_ stored: [Entry]) -> [Entry] {
        var seen = Set<HomeSection>()
        let known = stored.filter { seen.insert($0.section).inserted }
        return known + HomeSection.allCases.filter { !seen.contains($0) }.map { Entry(section: $0, isOn: true) }
    }
}
