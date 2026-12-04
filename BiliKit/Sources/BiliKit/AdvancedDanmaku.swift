import Foundation

/// A mode-7 ("高级弹幕") comment: positioned, optionally moving / fading / rotated text.
///
/// The content is a JSON array (numbers are often sent as strings):
/// `[startX, startY, "alphaFrom-alphaTo", duration, text, rotateZ, rotateY,
///   endX, endY, moveDuration(ms), moveDelay(ms), stroke, fontName, linear, …]`.
/// A coordinate ≤ 1 is a fraction of the player; a larger one is pixels on Bilibili's legacy
/// 682 × 438 stage (each value is judged on its own, as the web player does). The text uses a literal `/n` for line breaks.
public struct AdvancedDanmaku: Sendable, Equatable {
    public static let stageSize = (width: 682.0, height: 438.0)

    public var startX: Double
    public var startY: Double
    public var endX: Double
    public var endY: Double
    public var alphaFrom: Double
    public var alphaTo: Double
    /// Seconds the comment stays on screen.
    public var duration: Double
    public var text: String
    /// Degrees.
    public var rotateZ: Double
    public var rotateY: Double
    /// Seconds after appearing that the move starts / how long it takes.
    public var moveDelay: Double
    public var moveDuration: Double
    public var stroke: Bool
    public var linear: Bool

    /// Parses a mode-7 content string; `nil` if it isn't the JSON-array form.
    public static func parse(_ content: String) -> AdvancedDanmaku? {
        guard content.hasPrefix("["),
              let arr = try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? [Any],
              arr.count >= 5 else { return nil }
        func num(_ i: Int) -> Double? {
            guard i < arr.count else { return nil }
            switch arr[i] {
            case let n as NSNumber: return n.doubleValue
            case let s as String: return Double(s.trimmingCharacters(in: .whitespaces))
            default: return nil
            }
        }
        func bool(_ i: Int) -> Bool? {
            guard i < arr.count else { return nil }
            switch arr[i] {
            case let n as NSNumber: return n.doubleValue != 0
            case let s as String: return s == "true" || s == "1"
            default: return nil
            }
        }
        guard let x = num(0), let y = num(1) else { return nil }
        var alphaFrom = 1.0, alphaTo = 1.0
        if 2 < arr.count {
            if let s = arr[2] as? String {
                let parts = s.split(separator: "-").compactMap { Double($0) }
                if let a = parts.first { alphaFrom = a; alphaTo = parts.count > 1 ? parts[1] : a }
            } else if let a = num(2) { alphaFrom = a; alphaTo = a }
        }
        let text = (arr[4] as? String) ?? (arr[4] as? NSNumber)?.stringValue ?? ""
        let endX = num(7) ?? x, endY = num(8) ?? y
        return AdvancedDanmaku(
            startX: x, startY: y, endX: endX, endY: endY,
            alphaFrom: clamp01(alphaFrom), alphaTo: clamp01(alphaTo),
            duration: max(0.1, num(3) ?? 4),
            text: text.replacingOccurrences(of: "/n", with: "\n"),
            rotateZ: num(5) ?? 0, rotateY: num(6) ?? 0,
            moveDelay: max(0, (num(10) ?? 0) / 1000), moveDuration: max(0, (num(9) ?? 0) / 1000),
            stroke: bool(11) ?? true, linear: bool(13) ?? false)
    }

    /// Start / end point in a player of `width` × `height`.
    public func points(width: Double, height: Double) -> (start: (x: Double, y: Double), end: (x: Double, y: Double)) {
        func px(_ v: Double, _ size: Double, _ stage: Double) -> Double { v <= 1 ? v * size : v * size / stage }
        let w = Self.stageSize.width, h = Self.stageSize.height
        return ((px(startX, width, w), px(startY, height, h)), (px(endX, width, w), px(endY, height, h)))
    }

    private static func clamp01(_ v: Double) -> Double { min(1, max(0, v)) }
}
