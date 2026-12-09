import AVFoundation

/// Plays the phone's sound: raw 16-bit stereo samples at 48 kHz (scrcpy's "raw" audio codec, which needs no decoder),
/// converted to the engine's float format. Wi-Fi delivers packets in bursts, so a little is buffered; when more than
/// that piles up (the Mac fell behind), packets are dropped to keep the sound in step with the picture.
final class AudioPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    private let lock = NSLock()
    private var queued = 0  // frames scheduled and not played yet
    private static let maxQueued = 48_000 / 5  // 200 ms

    init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            node.play()
        } catch {
            note("Couldn't start the sound: \(error.localizedDescription)")
        }
    }

    /// Interleaved little-endian 16-bit samples, left and right.
    func play(_ packet: Data) {
        let frames = packet.count / 4
        guard frames > 0, engine.isRunning, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channels = buffer.floatChannelData else { return }
        guard enqueue(frames) else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        packet.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for i in 0..<frames {
                channels[0][i] = Float(Int16(littleEndian: samples[2 * i])) / 32768
                channels[1][i] = Float(Int16(littleEndian: samples[2 * i + 1])) / 32768
            }
        }
        node.scheduleBuffer(buffer) { [weak self] in self?.dequeue(frames) }
    }

    func stop() {
        node.stop()
        engine.stop()
    }

    private func enqueue(_ frames: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard queued + frames <= Self.maxQueued else { return false }
        queued += frames
        return true
    }

    private func dequeue(_ frames: Int) {
        lock.lock()
        queued -= frames
        lock.unlock()
    }
}
