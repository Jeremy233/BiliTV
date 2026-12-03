import Foundation

/// Errors surfaced by BiliKit.
public enum BiliError: Error, Sendable, CustomStringConvertible {
    /// Non-zero `code` in the JSON envelope.
    case api(code: Int, message: String)
    /// HTTP status other than 2xx.
    case http(status: Int)
    /// `code == 0` but `data`/`result` missing.
    case emptyPayload
    /// A WBI endpoint answered with only a `v_voucher` (risk control / bad signature).
    case riskControl(voucher: String)
    case invalidResponse
    case keychain(OSStatus)

    public var description: String {
        switch self {
        case let .api(code, message): "Bilibili API error \(code): \(message)"
        case let .http(status): "HTTP \(status)"
        case .emptyPayload: "Empty payload"
        case let .riskControl(v): "Risk control (v_voucher=\(v)); request rejected"
        case .invalidResponse: "Invalid response"
        case let .keychain(s): "Keychain error \(s)"
        }
    }

    public var isNotLoggedIn: Bool {
        if case .api(-101, _) = self { return true }
        return false
    }
}

/// `{code, message, ttl, data}` – pgc endpoints use `result` instead of `data`.
struct Envelope<T: Decodable>: Decodable {
    let code: Int
    let message: String?
    let payload: T?

    enum CodingKeys: String, CodingKey { case code, message, data, result }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(Int.self, forKey: .code)
        message = try c.decodeIfPresent(String.self, forKey: .message)
        if code != 0 {
            // Error payloads are often shaped differently; don't fail decoding on them.
            payload = (try? c.decodeIfPresent(T.self, forKey: .data)) ?? nil
        } else if c.contains(.data), try !c.decodeNil(forKey: .data) {
            payload = try c.decode(T.self, forKey: .data)
        } else if c.contains(.result), try !c.decodeNil(forKey: .result) {
            payload = try c.decode(T.self, forKey: .result)
        } else {
            payload = nil
        }
    }

    func unwrap() throws -> T {
        guard code == 0 else { throw BiliError.api(code: code, message: message ?? "") }
        guard let payload else { throw BiliError.emptyPayload }
        return payload
    }
}

/// Used to detect `{"data":{"v_voucher":"…"}}` answers.
struct VoucherProbe: Decodable {
    struct D: Decodable { let v_voucher: String? }
    let code: Int
    let data: D?
}

/// Decodes anything (used where only `code` matters).
struct IgnoredPayload: Decodable { init(from decoder: Decoder) throws {} }
