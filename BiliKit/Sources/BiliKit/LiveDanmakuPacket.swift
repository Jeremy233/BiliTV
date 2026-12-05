import Compression
import Foundation

/// One packet of the live danmaku socket (`wss://<host>/sub`).
///
/// Every packet starts with a 16-byte big-endian header: packet length (UInt32, header included),
/// header length (UInt16, always 16), protocol version (UInt16), operation (UInt32), sequence (UInt32).
/// Body by protocol version: 0 JSON, 1 small binary (heartbeat reply, auth), 2 zlib, 3 brotli.
/// A compressed body holds several complete packets.
struct LivePacket: Equatable, Sendable {
    enum Operation: UInt32 {
        case heartbeat = 2
        /// Body: popularity as UInt32 (the old 人气值).
        case heartbeatReply = 3
        /// Body: one JSON command (`{"cmd": "DANMU_MSG", …}`).
        case command = 5
        case auth = 7
        /// Body: `{"code":0}` when the token was accepted, `{"code":-101}` when not.
        case authReply = 8
    }

    static let headerLength = 16

    var version: UInt16
    var operation: UInt32
    var sequence: UInt32
    var body: Data

    init(version: UInt16, operation: UInt32, sequence: UInt32 = 1, body: Data) {
        self.version = version; self.operation = operation; self.sequence = sequence; self.body = body
    }

    /// An outgoing packet as the web client sends it: version 1, sequence 1.
    init(_ operation: Operation, body: Data) {
        self.init(version: 1, operation: operation.rawValue, body: body)
    }

    var encoded: Data {
        var out = Data(capacity: Self.headerLength + body.count)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.bigEndian) { out.append(contentsOf: $0) } }
        put(UInt32(Self.headerLength + body.count))
        put(UInt16(Self.headerLength))
        put(version)
        put(operation)
        put(sequence)
        out.append(body)
        return out
    }
}

enum LivePacketError: Error, Equatable {
    /// Header length below 16, or packet length below header length.
    case malformedHeader
    /// Declared length is over ``LivePacketDecoder/maxPacketLength``; the stream can't be trusted.
    case packetTooLarge(Int)
    case decompressionFailed
    /// A compressed body ended in the middle of an inner packet.
    case truncatedPayload
}

/// Turns socket messages into packets. A packet split across messages is kept until the rest
/// arrives; compressed bodies are unpacked (recursively) into the packets they hold.
struct LivePacketDecoder {
    static let maxPacketLength = 8 << 20

    private var pending: [UInt8] = []

    /// Bytes held back while waiting for the rest of a packet.
    var pendingCount: Int { pending.count }

    mutating func feed(_ data: Data) throws -> [LivePacket] {
        pending.append(contentsOf: data)
        let (packets, used) = try Self.split(pending)
        pending.removeFirst(used)
        return try packets.flatMap(Self.expand)
    }

    /// The complete packets at the start of `bytes`, and how many bytes they cover.
    static func split(_ bytes: [UInt8]) throws -> (packets: [LivePacket], used: Int) {
        var packets: [LivePacket] = []
        var i = 0
        while bytes.count - i >= LivePacket.headerLength {
            let length = Int(read32(bytes, i))
            let headerLength = Int(read16(bytes, i + 4))
            guard headerLength >= LivePacket.headerLength, length >= headerLength else { throw LivePacketError.malformedHeader }
            guard length <= maxPacketLength else { throw LivePacketError.packetTooLarge(length) }
            guard bytes.count - i >= length else { break }
            packets.append(LivePacket(version: read16(bytes, i + 6), operation: read32(bytes, i + 8),
                                      sequence: read32(bytes, i + 12), body: Data(bytes[(i + headerLength)..<(i + length)])))
            i += length
        }
        return (packets, i)
    }

    static func expand(_ packet: LivePacket) throws -> [LivePacket] {
        let algorithm: compression_algorithm
        switch packet.version {
        case 2: algorithm = COMPRESSION_ZLIB
        case 3: algorithm = COMPRESSION_BROTLI
        default: return [packet]
        }
        let inner = try [UInt8](inflate(packet.body, algorithm: algorithm))
        let (packets, used) = try split(inner)
        guard used == inner.count else { throw LivePacketError.truncatedPayload }
        return try packets.flatMap(expand)
    }

    private static func read16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) << 8 | UInt16(b[i + 1]) }
    private static func read32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
    }

    /// Decompresses a whole zlib (RFC 1950) or brotli stream. Apple's `COMPRESSION_ZLIB` is raw
    /// deflate, so the 2-byte zlib header is skipped; the Adler-32 trailer is ignored.
    static func inflate(_ data: Data, algorithm: compression_algorithm) throws -> Data {
        var input = [UInt8](data)
        if algorithm == COMPRESSION_ZLIB {
            guard input.count >= 2, input[0] & 0x0F == 8, (UInt16(input[0]) << 8 | UInt16(input[1])) % 31 == 0,
                  input[1] & 0x20 == 0 else { throw LivePacketError.decompressionFailed }
            input.removeFirst(2)
        }
        guard !input.isEmpty else { throw LivePacketError.decompressionFailed }

        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, algorithm) == COMPRESSION_STATUS_OK else {
            throw LivePacketError.decompressionFailed
        }
        defer { compression_stream_destroy(stream) }

        let chunk = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: chunk)
        var out = Data()
        return try input.withUnsafeBufferPointer { src in
            stream.pointee.src_ptr = src.baseAddress!
            stream.pointee.src_size = src.count
            while true {
                let status = buffer.withUnsafeMutableBufferPointer { dst in
                    stream.pointee.dst_ptr = dst.baseAddress!
                    stream.pointee.dst_size = chunk
                    return compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                }
                let produced = chunk - stream.pointee.dst_size
                out.append(contentsOf: buffer[0..<produced])
                switch status {
                case COMPRESSION_STATUS_END:
                    return out
                case COMPRESSION_STATUS_OK where produced > 0 && out.count <= maxPacketLength:
                    continue
                default:
                    // An error, an input that ends early (no progress), or an absurd expansion.
                    throw LivePacketError.decompressionFailed
                }
            }
        }
    }
}
