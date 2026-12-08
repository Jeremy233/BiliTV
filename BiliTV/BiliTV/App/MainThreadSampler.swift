#if DEBUG && arch(arm64)
import Darwin
import Foundation
import MachO
import QuartzCore

/// Where the main thread is while a frame is late (`-framePacing`, debug builds). A thread of its own
/// stops the main thread every 2.5 ms, notes its call stack, and lets it go; `FramePacingProbe` asks
/// for the stacks taken during each late frame and appends them to `Library/Caches/frame-stacks.bin`.
/// The addresses are turned into names on the Mac (`atos`, with the images in `frame-pacing.json`).
///
/// Nothing here may allocate or take a lock between stopping the main thread and letting it go: the
/// main thread may hold the same lock.
final class MainThreadSampler: @unchecked Sendable {
    struct Image: Encodable {
        let name: String
        /// Where its Mach-O header is loaded.
        let address: UInt
    }

    private static let depth = 256
    private static let slots = 2048
    /// A slot: the time (a Double's bits), the number of frames, the frames.
    private static let stride = depth + 2
    /// Return addresses of system code are signed: the address is in the low 39 bits.
    private static let addressBits: UInt = 0x0000_007F_FFFF_FFFF

    private let ring = UnsafeMutablePointer<UInt>.allocate(capacity: slots * stride)
    private var written = 0
    private let thread: thread_t
    private let stackLow: UInt
    private let stackHigh: UInt

    /// Call on the main thread.
    init() {
        let main = pthread_self()
        thread = pthread_mach_thread_np(main)
        stackHigh = UInt(bitPattern: pthread_get_stackaddr_np(main))
        stackLow = stackHigh - UInt(pthread_get_stacksize_np(main))
        ring.initialize(repeating: 0, count: Self.slots * Self.stride)
        let sampler = Thread { [self] in run() }
        sampler.name = "main thread sampler"
        sampler.qualityOfService = .userInteractive
        sampler.start()
    }

    /// The images loaded now, for turning addresses into names.
    static func images() -> [Image] {
        (0..<_dyld_image_count()).compactMap { i in
            guard let header = _dyld_get_image_header(i), let name = _dyld_get_image_name(i) else { return nil }
            return Image(name: String(cString: name), address: UInt(bitPattern: header))
        }
    }

    private func run() {
        var state = arm_thread_state64_t()
        let words = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        while true {
            usleep(2500)
            let slot = ring + (written % Self.slots) * Self.stride
            let now = CACurrentMediaTime()
            guard thread_suspend(thread) == KERN_SUCCESS else { continue }
            var count = words
            let result = withUnsafeMutablePointer(to: &state) { pointer in
                pointer.withMemoryRebound(to: natural_t.self, capacity: Int(words)) { thread_get_state(thread, 6 /* ARM_THREAD_STATE64 */, $0, &count) }
            }
            var n = 0
            if result == KERN_SUCCESS {
                slot[2] = UInt(state.__pc) & Self.addressBits
                slot[3] = UInt(state.__lr) & Self.addressBits
                n = 2
                var frame = UInt(state.__fp)
                while n < Self.depth, frame >= stackLow, frame &+ 16 <= stackHigh, frame & 7 == 0 {
                    let record = UnsafePointer<UInt>(bitPattern: frame)!
                    let caller = record[1] & Self.addressBits
                    let up = record[0]
                    if caller == 0 { break }
                    slot[2 + n] = caller
                    n += 1
                    if up <= frame { break }
                    frame = up
                }
            }
            thread_resume(thread)
            slot[0] = UInt(now.bitPattern)
            slot[1] = UInt(n)
            written += 1
        }
    }

    /// The stacks taken between two times (`CACurrentMediaTime`), oldest first, as records of
    /// `time: Float64, count: UInt32, frames: UInt64 × count`, innermost frame first. `origin` is
    /// taken off the times.
    func stacks(from start: CFTimeInterval, to end: CFTimeInterval, origin: CFTimeInterval) -> Data {
        var found: [Int] = []
        var index = written - 1
        let oldest = max(0, written - Self.slots + 8)
        while index >= oldest {
            let time = Double(bitPattern: UInt64((ring + (index % Self.slots) * Self.stride)[0]))
            if time < start { break }
            if time <= end { found.append(index) }
            index -= 1
        }
        var data = Data()
        for index in found.reversed() {
            let slot = ring + (index % Self.slots) * Self.stride
            var time = Double(bitPattern: UInt64(slot[0])) - origin
            var count = UInt32(min(slot[1], UInt(Self.depth)))
            withUnsafeBytes(of: &time) { data.append(contentsOf: $0) }
            withUnsafeBytes(of: &count) { data.append(contentsOf: $0) }
            data.append(UnsafeBufferPointer(start: UnsafeRawPointer(slot + 2).assumingMemoryBound(to: UInt8.self), count: Int(count) * 8))
        }
        return data
    }
}
#endif
