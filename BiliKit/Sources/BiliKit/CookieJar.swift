import Foundation
import Security

/// A plain, Codable cookie (HTTPCookie is neither Codable nor Sendable).
public struct StoredCookie: Codable, Sendable, Hashable {
    public var name: String
    public var value: String
    public var domain: String
    public var path: String
    public var expires: Date?
    public var secure: Bool
    public var httpOnly: Bool

    public init(name: String, value: String, domain: String = ".bilibili.com", path: String = "/",
                expires: Date? = nil, secure: Bool = false, httpOnly: Bool = false) {
        self.name = name; self.value = value; self.domain = domain; self.path = path
        self.expires = expires; self.secure = secure; self.httpOnly = httpOnly
    }

    init(_ c: HTTPCookie) {
        self.init(name: c.name, value: c.value, domain: c.domain, path: c.path,
                  expires: c.expiresDate, secure: c.isSecure, httpOnly: c.isHTTPOnly)
    }

    func isExpired(at now: Date) -> Bool { expires.map { $0 <= now } ?? false }

    func matches(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let d = domain.lowercased()
        let bare = d.hasPrefix(".") ? String(d.dropFirst()) : d
        let hostOK = host == bare || host.hasSuffix("." + bare)
        let pathOK = url.path.isEmpty || url.path.hasPrefix(path) || path == "/"
        let schemeOK = !secure || url.scheme == "https"
        return hostOK && pathOK && schemeOK
    }
}

extension StoredCookie: CustomStringConvertible, CustomDebugStringConvertible {
    /// `ab12…(len 222)` – never expose full cookie values in output or logs.
    public var maskedValue: String { "\(value.prefix(4))…(len \(value.count))" }
    public var description: String { "\(name)=\(maskedValue)" }
    public var debugDescription: String { description }
}

/// Where cookies are persisted between launches.
public protocol CookiePersistence: Sendable {
    func load() throws -> [StoredCookie]
    func save(_ cookies: [StoredCookie]) throws
}

/// In-memory, for tests and previews.
public final class MemoryCookiePersistence: CookiePersistence, @unchecked Sendable {
    private let lock = NSLock()
    private var cookies: [StoredCookie]
    public init(_ cookies: [StoredCookie] = []) { self.cookies = cookies }
    public func load() throws -> [StoredCookie] { lock.withLock { cookies } }
    public func save(_ c: [StoredCookie]) throws { lock.withLock { cookies = c } }
}

/// Stores the cookie list as one JSON blob in a generic-password Keychain item.
public struct KeychainCookiePersistence: CookiePersistence {
    public let service: String
    public let account: String

    public init(service: String = "BiliKit", account: String = "cookies") {
        self.service = service; self.account = account
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func load() throws -> [StoredCookie] {
        var q = baseQuery
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = out as? Data else { throw BiliError.keychain(status) }
        return try JSONDecoder().decode([StoredCookie].self, from: data)
    }

    public func save(_ cookies: [StoredCookie]) throws {
        if cookies.isEmpty {
            let s = SecItemDelete(baseQuery as CFDictionary)
            guard s == errSecSuccess || s == errSecItemNotFound else { throw BiliError.keychain(s) }
            return
        }
        let data = try JSONEncoder().encode(cookies)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw BiliError.keychain(status) }
    }
}

/// Cookie jar used instead of URLSession's HTTPCookieStorage so we fully control persistence.
public actor CookieJar {
    private var cookies: [StoredCookie]
    private let persistence: CookiePersistence

    public init(persistence: CookiePersistence) {
        self.persistence = persistence
        self.cookies = ((try? persistence.load()) ?? []).filter { !$0.isExpired(at: Date()) }
    }

    public var all: [StoredCookie] { cookies }

    public func value(named name: String) -> String? {
        cookies.first { $0.name == name && !$0.isExpired(at: Date()) }?.value
    }

    public var isLoggedIn: Bool { value(named: "SESSDATA") != nil }

    /// Why the cookies could not be written to the store, when the latest write failed. The jar
    /// keeps working regardless: cookies live in memory for the session, so a store that cannot be
    /// written (an unsigned simulator build has no Keychain) costs the login at the next launch,
    /// not the request at hand.
    public private(set) var persistenceError: (any Error)?

    /// `Cookie:` header for a request URL, or nil if nothing matches.
    func header(for url: URL) -> String? {
        let now = Date()
        let matching = cookies.filter { !$0.isExpired(at: now) && $0.matches(url) }
        guard !matching.isEmpty else { return nil }
        return matching.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    /// Ingest `Set-Cookie` headers from a response.
    func ingest(response: HTTPURLResponse, url: URL) {
        let fields = response.allHeaderFields.reduce(into: [String: String]()) { acc, kv in
            if let k = kv.key as? String, let v = kv.value as? String { acc[k] = v }
        }
        let new = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url).map(StoredCookie.init)
        merge(new)
    }

    public func merge(_ new: [StoredCookie]) {
        guard !new.isEmpty else { return }
        for c in new {
            cookies.removeAll { $0.name == c.name && $0.domain == c.domain && $0.path == c.path }
            if !c.isExpired(at: Date()) { cookies.append(c) }
        }
        do {
            try persistence.save(cookies)
            persistenceError = nil
        } catch {
            persistenceError = error
        }
    }

    /// Signing out. Unlike `merge`, this reports a store that could not be written: cookies left
    /// in the store would sign the user back in at the next launch.
    public func clear() throws {
        cookies = []
        try persistence.save([])
    }
}
