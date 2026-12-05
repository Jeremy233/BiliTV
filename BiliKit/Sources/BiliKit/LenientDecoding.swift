import Foundation

// Decoding helpers shared by the feature files. Bilibili's JSON is inconsistent: a flag arrives as
// a boolean, a number or a string depending on the endpoint, and one malformed list item must not
// fail a whole page. `FlexInt` (numbers sent as strings) lives in Feeds.swift.

/// A flag sent as `true`/`false`, `0`/`1` or `"0"`/`"1"`.
struct FlexBool: Decodable, Sendable {
    let value: Bool
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { value = b }
        else if let i = try? c.decode(Int.self) { value = i != 0 }
        else if let s = try? c.decode(String.self) { value = s == "1" || s.lowercased() == "true" }
        else { value = false }
    }
}

/// A JSON array that drops null and undecodable elements, so one odd item never fails a page.
struct LossyArray<Element: Decodable>: Decodable {
    let elements: [Element]
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !c.isAtEnd {
            if try c.decodeNil() { continue }
            // A failed decode does not advance the container, so consume the element explicitly.
            if let e = try? c.decode(Element.self) { out.append(e) } else { _ = try c.decode(IgnoredPayload.self) }
        }
        elements = out
    }
}

extension LossyArray: Sendable where Element: Sendable {}
