import Foundation

/// A top-level live area (分区), e.g. 网游, with its sub-areas.
public struct LiveArea: Sendable, Hashable, Identifiable {
    public let id: Int
    public let name: String
    /// The API has no icon for parent areas; sub-areas have one each.
    public let subAreas: [LiveSubArea]

    public init(id: Int, name: String, subAreas: [LiveSubArea]) {
        self.id = id; self.name = name; self.subAreas = subAreas
    }
}

/// A sub-area, e.g. 英雄联盟 under 网游.
public struct LiveSubArea: Sendable, Hashable, Identifiable {
    public let id: Int
    public let parentID: Int
    public let name: String
    public let icon: URL?

    public init(id: Int, parentID: Int, name: String, icon: URL?) {
        self.id = id; self.parentID = parentID; self.name = name; self.icon = icon
    }
}

/// Decodes a JSON array, dropping elements that don't decode instead of failing the whole page.
struct LiveLossyList<Element: Decodable>: Decodable {
    let elements: [Element]

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !c.isAtEnd {
            if let e = try? c.decode(Element.self) { out.append(e) } else { _ = try c.decode(IgnoredPayload.self) }
        }
        elements = out
    }
}

/// `room/v1/Area/getList`: `data` is the list of parent areas. Ids of sub-areas come as strings.
struct LiveAreaListDTO: Decodable {
    struct Parent: Decodable {
        let id: FlexInt?
        let name: String?
        let list: LiveLossyList<Sub>?
    }
    struct Sub: Decodable {
        let id: FlexInt?
        let parent_id: FlexInt?
        let name: String?
        let pic: String?
    }

    let parents: [Parent]

    init(from decoder: Decoder) throws { parents = try LiveLossyList<Parent>(from: decoder).elements }

    var areas: [LiveArea] {
        parents.compactMap { p in
            guard let id = p.id?.value, let name = p.name else { return nil }
            let subs = (p.list?.elements ?? []).compactMap { s -> LiveSubArea? in
                guard let sid = s.id?.value, let n = s.name else { return nil }
                return LiveSubArea(id: sid, parentID: s.parent_id?.value ?? id, name: n, icon: BiliFormat.imageURL(s.pic))
            }
            return LiveArea(id: id, name: name, subAreas: subs)
        }
    }
}

extension BiliClient {
    /// Every parent area with its sub-areas, in the site's order.
    public func liveAreas() async throws -> [LiveArea] {
        try await get(LiveAreaListDTO.self, "https://api.live.bilibili.com/room/v1/Area/getList",
                      query: ["show_pinyin": "1"]).areas
    }
}
