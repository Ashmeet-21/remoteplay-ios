import AVFoundation
import os

/// Plays the console's audio (16-bit PCM from libchiaki's Opus decoder).
/// A small jitter buffer sits between the network thread and the audio thread:
/// - it starts playing once `targetMs` of audio is queued,
/// - it drops the oldest audio if more than `maxMs` builds up (keeps sound in sync with video),
/// - it plays silence on underrun instead of stalling.
final class AudioPlayer {
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private let ring: PCMRing
    private let channels: Int
    let rate: Double

    init(channels: Int, rate: Double, targetMs: Double = 60, maxMs: Double = 160) {
        self.channels = channels
        self.rate = rate
        let samplesPerMs = rate / 1000 * Double(channels)
        ring = PCMRing(capacity: Int(samplesPerMs * max(1000, maxMs * 1.25)), // room above the cap
                       target: Int(samplesPerMs * targetMs), max: Int(samplesPerMs * maxMs))
    }

    func start() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setPreferredIOBufferDuration(0.005)
        try? session.setActive(true)

        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)) else { return }
        let ring = self.ring
        let ch = channels
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, abl -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(abl)
            ring.read(frames: Int(frameCount), channels: ch) { frame, c, value in
                buffers[c].mData!.assumingMemoryBound(to: Float.self)[frame] = value
            }
            return noErr
        }
        source = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do { try engine.start() } catch { Log.shared.write(.error, "audio engine: \(error.localizedDescription)") }
    }

    /// Network thread: interleaved Int16 samples, `frames` per channel.
    func push(_ pcm: UnsafePointer<Int16>, frames: Int) {
        ring.write(pcm, count: frames * channels)
    }

    func stop() {
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    var bufferedMs: Double { Double(ring.count) / Double(channels) / rate * 1000 }
    var underruns: Int { ring.underruns }
}

/// Lock-protected ring of interleaved Int16 samples.
final class PCMRing: @unchecked Sendable {
    private var buf: [Int16]
    private var readPos = 0, writePos = 0
    private(set) var count = 0
    private(set) var underruns = 0
    private var primed = false
    private let target: Int, maxFill: Int
    private let lock = OSAllocatedUnfairLock()

    init(capacity: Int, target: Int, max: Int) {
        buf = [Int16](repeating: 0, count: capacity)
        self.target = target
        self.maxFill = max
    }

    func write(_ p: UnsafePointer<Int16>, count n: Int) {
        lock.lock(); defer { lock.unlock() }
        for i in 0..<n {
            buf[writePos] = p[i]
            writePos = (writePos + 1) % buf.count
            if count < buf.count { count += 1 } else { readPos = (readPos + 1) % buf.count }
        }
        // Too far behind live: skip ahead to the target fill (one small glitch beats growing delay)
        if count > maxFill {
            let drop = count - target
            readPos = (readPos + drop) % buf.count
            count -= drop
        }
        if count >= target { primed = true }
    }

    /// Audio thread. Calls `put(frame, channel, value)` for every output sample.
    func read(frames: Int, channels: Int, put: (Int, Int, Float) -> Void) {
        lock.lock(); defer { lock.unlock() }
        let needed = frames * channels
        if !primed || count < needed {
            if primed { underruns += 1; primed = false } // refill to target before playing again
            for f in 0..<frames { for c in 0..<channels { put(f, c, 0) } }
            return
        }
        for f in 0..<frames {
            for c in 0..<channels {
                put(f, c, Float(buf[readPos]) / 32768)
                readPos = (readPos + 1) % buf.count
            }
        }
        count -= needed
    }
}
