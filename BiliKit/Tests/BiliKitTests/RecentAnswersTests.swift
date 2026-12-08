import Foundation
import Testing
@testable import BiliKit

/// ``RecentAnswers``: one request for callers that ask together or shortly after each other, none
/// kept after a failure or once the answer is old; and the one `x/player/wbi/v2` answer that serves
/// both the player's extras and the person mask.
@Suite struct RecentAnswersTests {
    /// Counts the requests made; each answer is the count so far.
    actor Server {
        var requests = 0
        var failNext = false

        func answer(delay: Duration = .zero) async throws -> Int {
            requests += 1
            let n = requests
            if failNext { failNext = false; throw BiliError.invalidResponse }
            if delay > .zero { try await Task.sleep(for: delay) }
            return n
        }

        func failOnce() { failNext = true }
    }

    @Test func callersTogetherShareOneRequest() async throws {
        let answers = RecentAnswers<Int>(lifetime: .seconds(10))
        let server = Server()
        async let a = answers.value(for: "k") { try await server.answer(delay: .milliseconds(100)) }
        async let b = answers.value(for: "k") { try await server.answer(delay: .milliseconds(100)) }
        #expect(try await [a, b] == [1, 1])
        #expect(try await answers.value(for: "k") { try await server.answer() } == 1)
        #expect(await server.requests == 1)
    }

    @Test func otherKeysAskAgain() async throws {
        let answers = RecentAnswers<Int>(lifetime: .seconds(10))
        let server = Server()
        #expect(try await answers.value(for: "a") { try await server.answer() } == 1)
        #expect(try await answers.value(for: "b") { try await server.answer() } == 2)
        #expect(try await answers.value(for: "a") { try await server.answer() } == 1)
    }

    @Test func aFailureIsNotKept() async throws {
        let answers = RecentAnswers<Int>(lifetime: .seconds(10))
        let server = Server()
        await server.failOnce()
        await #expect(throws: BiliError.self) { try await answers.value(for: "k") { try await server.answer() } }
        #expect(try await answers.value(for: "k") { try await server.answer() } == 2)
    }

    @Test func anOldAnswerIsAskedForAgain() async throws {
        let answers = RecentAnswers<Int>(lifetime: .milliseconds(50))
        let server = Server()
        #expect(try await answers.value(for: "k") { try await server.answer() } == 1)
        try await Task.sleep(for: .milliseconds(80))
        #expect(try await answers.value(for: "k") { try await server.answer() } == 2)
    }

    @Test func onlyTheNewestKeysAreKept() async throws {
        let answers = RecentAnswers<Int>(lifetime: .seconds(10), capacity: 2)
        let server = Server()
        _ = try await answers.value(for: "a") { try await server.answer() }
        _ = try await answers.value(for: "b") { try await server.answer() }
        _ = try await answers.value(for: "c") { try await server.answer() }
        #expect(try await answers.value(for: "c") { try await server.answer() } == 3)
        #expect(try await answers.value(for: "a") { try await server.answer() } == 4)
    }

    @Test func onePlayerAnswerHasTheExtrasAndTheMask() throws {
        let answer = try envelope(#"""
        {"code":0,"data":{"last_play_time":95000,"last_play_cid":7,"need_login_subtitle":false,
          "subtitle":{"subtitles":[]},"dm_mask":{"fps":"25","mask_url":"//h/a.webmask"}}}
        """#, as: PlayerV2Answer.self)
        #expect(answer.extras.resumeSeconds == 95 && answer.extras.resumeCID == 7)
        #expect(answer.mask?.fps == 25)
        #expect(answer.mask?.url.absoluteString == "https://h/a.webmask")
        #expect(try envelope(#"{"code":0,"data":{"dm_mask":{"fps":"x"}}}"#, as: PlayerV2Answer.self).mask == nil)
    }
}
