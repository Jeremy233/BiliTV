import Compression
import Foundation
import Testing
@testable import BiliKit

/// Synthetic frames only: every packet is built here, then compressed with Apple's encoders.
@Suite struct LiveDanmakuPacketTests {
    private func command(_ json: String) -> LivePacket {
        LivePacket(version: 0, operation: LivePacket.Operation.command.rawValue, body: Data(json.utf8))
    }

    private func compress(_ data: Data, _ algorithm: compression_algorithm) -> Data {
        var out = [UInt8](repeating: 0, count: data.count + 1024)
        let n = data.withUnsafeBytes { src in
            compression_encode_buffer(&out, out.count, src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, algorithm)
        }
        precondition(n > 0)
        return Data(out[0..<n])
    }

    /// RFC 1950 framing around Apple's raw deflate, as the server sends it.
    private func zlib(_ data: Data) -> Data {
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        let adler = (b << 16 | a).bigEndian
        return Data([0x78, 0x9C]) + compress(data, COMPRESSION_ZLIB) + withUnsafeBytes(of: adler) { Data($0) }
    }

    private func wrapped(_ inner: [LivePacket], version: UInt16) -> LivePacket {
        let raw = inner.reduce(Data()) { $0 + $1.encoded }
        let body = version == 2 ? zlib(raw) : compress(raw, COMPRESSION_BROTLI)
        return LivePacket(version: version, operation: LivePacket.Operation.command.rawValue, sequence: 0, body: body)
    }

    private func decode(_ data: Data) throws -> [LivePacket] {
        var decoder = LivePacketDecoder()
        return try decoder.feed(data)
    }

    @Test func encodesHeaderBigEndian() {
        let auth = LivePacket(.auth, body: Data("{}".utf8)).encoded
        #expect([UInt8](auth) == [0, 0, 0, 18, 0, 16, 0, 1, 0, 0, 0, 7, 0, 0, 0, 1, 0x7B, 0x7D])
    }

    @Test func plainCommand() throws {
        let packets = try decode(command(#"{"cmd":"LIVE","roomid":1}"#).encoded)
        #expect(packets.count == 1)
        #expect(packets[0].operation == 5 && packets[0].version == 0)
        #expect(String(decoding: packets[0].body, as: UTF8.self) == #"{"cmd":"LIVE","roomid":1}"#)
    }

    @Test func severalPacketsInOneMessage() throws {
        let reply = LivePacket(version: 1, operation: LivePacket.Operation.heartbeatReply.rawValue, body: Data([0, 0, 0x30, 0x39]))
        let authOK = LivePacket(version: 1, operation: LivePacket.Operation.authReply.rawValue, body: Data(#"{"code":0}"#.utf8))
        let packets = try decode(authOK.encoded + reply.encoded + command(#"{"cmd":"A"}"#).encoded)
        #expect(packets.map(\.operation) == [8, 3, 5])
        #expect(packets[1].body == Data([0, 0, 0x30, 0x39]))
    }

    @Test func zlibBodyHoldsNestedPackets() throws {
        let inner = (1...3).map { command(#"{"cmd":"DANMU_MSG","n":\#($0)}"#) }
        let packets = try decode(wrapped(inner, version: 2).encoded)
        #expect(packets == inner)
    }

    @Test func brotliBodyHoldsNestedPackets() throws {
        let inner = [command(#"{"cmd":"WATCHED_CHANGE"}"#), command(String(repeating: "弹", count: 3000))]
        let packets = try decode(wrapped(inner, version: 3).encoded)
        #expect(packets == inner)
    }

    @Test func compressedInsideCompressed() throws {
        let leaf = command(#"{"cmd":"SUPER_CHAT_MESSAGE"}"#)
        let packets = try decode(wrapped([wrapped([leaf], version: 2), leaf], version: 3).encoded)
        #expect(packets == [leaf, leaf])
    }

    @Test func packetSplitAcrossMessages() throws {
        let a = wrapped([command(#"{"cmd":"A"}"#)], version: 3).encoded
        let b = command(#"{"cmd":"B"}"#).encoded
        let all = a + b
        var decoder = LivePacketDecoder()
        // Cut inside the first header, then inside the second body.
        #expect(try decoder.feed(all.prefix(7)).isEmpty)
        #expect(decoder.pendingCount == 7)
        let cut = a.count + 20
        let first = try decoder.feed(all[7..<cut])
        #expect(first.map { String(decoding: $0.body, as: UTF8.self) } == [#"{"cmd":"A"}"#])
        let second = try decoder.feed(all[cut...])
        #expect(second.map { String(decoding: $0.body, as: UTF8.self) } == [#"{"cmd":"B"}"#])
        #expect(decoder.pendingCount == 0)
    }

    @Test func truncatedInputWaitsForMore() throws {
        let data = command(#"{"cmd":"LIVE"}"#).encoded
        var decoder = LivePacketDecoder()
        #expect(try decoder.feed(data.dropLast()).isEmpty)
        #expect(decoder.pendingCount == data.count - 1)
    }

    @Test func malformedHeadersThrow() {
        var shortHeader = [UInt8](command("{}").encoded)
        shortHeader[5] = 12
        #expect(throws: LivePacketError.malformedHeader) { try decode(Data(shortHeader)) }
        var shortPacket = [UInt8](command("{}").encoded)
        shortPacket[3] = 15
        #expect(throws: LivePacketError.malformedHeader) { try decode(Data(shortPacket)) }
        let huge = Data([0x7F, 0, 0, 0, 0, 16, 0, 0, 0, 0, 0, 5, 0, 0, 0, 1])
        #expect(throws: LivePacketError.packetTooLarge(0x7F00_0000)) { try decode(huge) }
    }

    @Test func truncatedCompressedBodyThrows() {
        var p = wrapped([command(String(repeating: "x", count: 500))], version: 3)
        p.body = p.body.prefix(p.body.count / 2)
        #expect(throws: LivePacketError.decompressionFailed) { try decode(p.encoded) }
        var z = wrapped([command(String(repeating: "y", count: 500))], version: 2)
        z.body = z.body.prefix(z.body.count / 2)
        #expect(throws: LivePacketError.decompressionFailed) { try decode(z.encoded) }
    }

    @Test func compressedBodyEndingInsideAPacketThrows() {
        let raw = command(#"{"cmd":"A"}"#).encoded.dropLast(3)
        let p = LivePacket(version: 3, operation: 5, body: compress(Data(raw), COMPRESSION_BROTLI))
        #expect(throws: LivePacketError.truncatedPayload) { try decode(p.encoded) }
    }

    @Test func badZlibHeaderThrows() {
        let p = LivePacket(version: 2, operation: 5, body: Data([0x12, 0x34, 0x56]))
        #expect(throws: LivePacketError.decompressionFailed) { try decode(p.encoded) }
    }
}
