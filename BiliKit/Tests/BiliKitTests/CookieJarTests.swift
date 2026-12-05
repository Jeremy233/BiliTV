import Foundation
import Testing
@testable import BiliKit

/// A store that cannot be written, like the Keychain of an unsigned simulator build.
private struct UnwritableStore: CookiePersistence {
    func load() throws -> [StoredCookie] { throw BiliError.keychain(-34018) }
    func save(_ cookies: [StoredCookie]) throws { throw BiliError.keychain(-34018) }
}

@Suite struct CookieJarTests {
    @Test func cookiesWorkForTheSessionWhenTheStoreCannotBeWritten() async {
        let jar = CookieJar(persistence: UnwritableStore())
        await jar.merge([StoredCookie(name: "buvid3", value: "device-id")])

        #expect(await jar.value(named: "buvid3") == "device-id")
        #expect(await jar.header(for: URL(string: "https://api.bilibili.com/x/web-interface/nav")!) == "buvid3=device-id")
        #expect(await jar.persistenceError != nil)
    }

    @Test func aLaterSuccessfulWriteClearsTheError() async {
        let jar = CookieJar(persistence: MemoryCookiePersistence())
        await jar.merge([StoredCookie(name: "buvid3", value: "device-id")])
        #expect(await jar.persistenceError == nil)
    }

    @Test func signingOutStillReportsAStoreThatCannotBeWritten() async {
        let jar = CookieJar(persistence: UnwritableStore())
        await jar.merge([StoredCookie(name: "SESSDATA", value: "session")])
        await #expect(throws: BiliError.self) { try await jar.clear() }
        #expect(await jar.isLoggedIn == false)
    }
}
