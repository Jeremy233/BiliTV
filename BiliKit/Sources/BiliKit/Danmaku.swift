import Foundation

/// One comment (弹幕) from `x/v2/dm/web/seg.so` (protobuf `DmSegMobileReply.elems`).
///
/// Field numbers follow bilibili-API-collect `grpc_api/bilibili/community/service/dm/v1/dm.proto`
/// (`DanmakuElem`): 1 id, 2 progress, 3 mode, 4 fontsize, 5 color, 6 midHash, 7 content,
/// 8 ctime, 9 weight, 10 action, 11 pool, 12 idStr, 13 attr.
public struct Danmaku: Sendable, Equatable, Hashable {
    public enum Mode: Int, Sendable {
        case scroll = 1
        case bottom = 4
        case top = 5
        case reverse = 6
        case advanced = 7
        case code = 8
        case bas = 9
    }

    public var id: Int64 = 0
    /// Appearance time in milliseconds from the start of the video.
    public var progressMs: Int32 = 0
    /// Raw mode value (see ``Mode``); 2 and 3 are also scrolling in the old format.
    public var mode: Int32 = 1
    public var fontSize: Int32 = 25
    /// 0xRRGGBB.
    public var color: UInt32 = 0xFFFFFF
    public var content: String = ""
    /// Sender's uid hash (CRC32 of the uid, lower-case hex) — what 用户屏蔽 rules match.
    public var midHash: String = ""
    /// Bilibili's 智能云屏蔽 weight (seen 1…11 live; higher = better). The web player hides
    /// comments whose weight is below the chosen level.
    public var weight: Int32 = 0
    /// 0 normal, 1 subtitle, 2 special.
    public var pool: Int32 = 0
    public var attr: Int32 = 0

    public init() {}

    public init(id: Int64 = 0, progressMs: Int32, mode: Int32 = 1, fontSize: Int32 = 25,
                color: UInt32 = 0xFFFFFF, content: String, midHash: String = "", weight: Int32 = 0, pool: Int32 = 0) {
        self.id = id; self.progressMs = progressMs; self.mode = mode; self.fontSize = fontSize
        self.color = color; self.content = content; self.midHash = midHash; self.weight = weight; self.pool = pool
    }

    public var seconds: Double { Double(progressMs) / 1000 }

    /// The kinds a native renderer can show: scroll (1/2/3), bottom (4), top (5), reverse (6)
    /// and positioned "advanced" (7, see ``AdvancedDanmaku``). Code (8) and BAS (9) need a script
    /// engine and are skipped.
    public var displayMode: Mode? {
        switch mode {
        case 1, 2, 3: .scroll
        case 4: .bottom
        case 5: .top
        case 6: .reverse
        case 7: .advanced
        default: nil
        }
    }
}

public enum DanmakuDecodeError: Error, Equatable {
    case truncated
    case badWireType(Int)
}

/// Minimal protobuf reader (varint, 64-bit, length-delimited, 32-bit), enough for `DmSegMobileReply`.
struct ProtoReader {
    let bytes: [UInt8]
    var i: Int
    let end: Int

    init(_ bytes: [UInt8], range: Range<Int>? = nil) {
        self.bytes = bytes
        i = range?.lowerBound ?? 0
        end = range?.upperBound ?? bytes.count
    }

    var atEnd: Bool { i >= end }

    mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            guard i < end, shift < 64 else { throw DanmakuDecodeError.truncated }
            let b = bytes[i]; i += 1
            result |= UInt64(b & 0x7F) << shift
            if b & 0x80 == 0 { return result }
            shift += 7
        }
    }

    /// Returns (field number, wire type).
    mutating func tag() throws -> (Int, Int) {
        let t = try varint()
        return (Int(t >> 3), Int(t & 7))
    }

    mutating func lengthDelimited() throws -> Range<Int> {
        let n = try varint()
        guard n <= UInt64(end - i) else { throw DanmakuDecodeError.truncated }
        let r = i..<(i + Int(n))
        i += Int(n)
        return r
    }

    mutating func skip(wireType: Int) throws {
        switch wireType {
        case 0: _ = try varint()
        case 1: guard end - i >= 8 else { throw DanmakuDecodeError.truncated }; i += 8
        case 2: _ = try lengthDelimited()
        case 5: guard end - i >= 4 else { throw DanmakuDecodeError.truncated }; i += 4
        default: throw DanmakuDecodeError.badWireType(wireType)
        }
    }
}

public enum DanmakuDecoder {
    /// Decodes a `DmSegMobileReply` body into its elements (unknown fields are skipped).
    public static func decodeSegment(_ data: Data) throws -> [Danmaku] {
        let bytes = [UInt8](data)
        var r = ProtoReader(bytes)
        var out: [Danmaku] = []
        while !r.atEnd {
            let (field, wire) = try r.tag()
            if field == 1 && wire == 2 {
                let range = try r.lengthDelimited()
                out.append(try decodeElem(bytes, range))
            } else {
                try r.skip(wireType: wire)
            }
        }
        return out
    }

    static func decodeElem(_ bytes: [UInt8], _ range: Range<Int>) throws -> Danmaku {
        var r = ProtoReader(bytes, range: range)
        var d = Danmaku()
        d.mode = 0   // proto3 default when the field is absent
        while !r.atEnd {
            let (field, wire) = try r.tag()
            switch (field, wire) {
            case (1, 0): d.id = Int64(bitPattern: try r.varint())
            case (2, 0): d.progressMs = Int32(truncatingIfNeeded: try r.varint())
            case (3, 0): d.mode = Int32(truncatingIfNeeded: try r.varint())
            case (4, 0): d.fontSize = Int32(truncatingIfNeeded: try r.varint())
            case (5, 0): d.color = UInt32(truncatingIfNeeded: try r.varint())
            case (6, 2):
                let s = try r.lengthDelimited()
                d.midHash = String(decoding: bytes[s], as: UTF8.self)
            case (7, 2):
                let s = try r.lengthDelimited()
                d.content = String(decoding: bytes[s], as: UTF8.self)
            case (9, 0): d.weight = Int32(truncatingIfNeeded: try r.varint())
            case (11, 0): d.pool = Int32(truncatingIfNeeded: try r.varint())
            case (13, 0): d.attr = Int32(truncatingIfNeeded: try r.varint())
            default: try r.skip(wireType: wire)
            }
        }
        return d
    }
}

extension BiliClient {
    /// Length of one danmaku segment.
    public static let danmakuSegmentSeconds: Double = 360

    /// 1-based segment index that covers `seconds`.
    public static func danmakuSegmentIndex(at seconds: Double) -> Int {
        max(1, Int(max(0, seconds) / danmakuSegmentSeconds) + 1)
    }

    /// Fetches one 6-minute danmaku segment (`segmentIndex` is 1-based) of video part `cid`,
    /// sorted by time. A segment past the end (HTTP 304 / empty body) yields `[]`.
    public func danmakuSegment(cid: Int, segmentIndex: Int) async throws -> [Danmaku] {
        let data: Data
        do {
            data = try await getData("https://api.bilibili.com/x/v2/dm/web/seg.so",
                                     query: ["type": "1", "oid": String(cid), "segment_index": String(segmentIndex)])
        } catch BiliError.http(status: 304) {
            return []   // a segment past the end of the video
        }
        // Errors come back as a JSON envelope instead of protobuf.
        if data.first == UInt8(ascii: "{") {
            let env = try decoder.decode(Envelope<VoucherProbe.D>.self, from: data)
            if env.code != 0 { throw BiliError.api(code: env.code, message: env.message ?? "") }
            return []
        }
        return try DanmakuDecoder.decodeSegment(data).sorted { $0.progressMs < $1.progressMs }
    }

    /// cid of 1-based part `page` of `bvid`, via the light `x/player/pagelist` endpoint
    /// (works without login; `view` is risk-controlled more often for anonymous clients).
    public func cid(bvid: String, page: Int = 1) async throws -> Int {
        let pages = try await get([PageInfo].self, "https://api.bilibili.com/x/player/pagelist", query: ["bvid": bvid])
        if let p = pages.first(where: { $0.page == page }) ?? pages.first { return p.cid }
        throw BiliError.emptyPayload
    }
}

/// One entry of `x/player/pagelist`.
public struct PageInfo: Decodable, Sendable {
    public let cid: Int
    public let page: Int
    public let part: String?
    public let duration: Int?
}
