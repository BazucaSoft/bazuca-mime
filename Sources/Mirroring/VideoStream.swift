import AVFoundation

/// Shows the phone's H.264 stream. Android's encoder writes Annex B (NAL units after 00 00 01 start codes); the
/// display layer takes the same units with a 4-byte length in front instead (AVCC), decodes them in hardware and
/// shows each frame as soon as it arrives.
final class VideoStream {
    let layer = AVSampleBufferDisplayLayer()
    private var format: CMVideoFormatDescription?

    init() {
        layer.videoGravity = .resize  // the view gives it exactly the phone's proportions
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
    }

    /// A config packet: the stream's parameter sets (SPS and PPS), sent first and again when the phone turns.
    func configure(_ packet: Data) {
        let units = Self.nalUnits(packet)
        guard let sps = units.first(where: { $0.first.map { $0 & 0x1F } == 7 }),
              let pps = units.first(where: { $0.first.map { $0 & 0x1F } == 8 }) else { return }
        var description: CMVideoFormatDescription?
        sps.withUnsafeBytes { s in
            pps.withUnsafeBytes { p in
                let sets = [s.bindMemory(to: UInt8.self).baseAddress!, p.bindMemory(to: UInt8.self).baseAddress!]
                let sizes = [sps.count, pps.count]
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: 2, parameterSetPointers: sets, parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4, formatDescriptionOut: &description)
            }
        }
        format = description
    }

    /// A frame: shown at once (no timing: the newest picture is the right one).
    func show(_ packet: Data) {
        guard let format else { return }
        var avcc = Data(capacity: packet.count + 16)
        for unit in Self.nalUnits(packet) {
            avcc.appendBigEndian(UInt32(unit.count))
            avcc.append(unit)
        }
        guard let sample = Self.sampleBuffer(avcc, format: format) else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        if #available(macOS 14, *) {
            let renderer = layer.sampleBufferRenderer
            if renderer.status == .failed { renderer.flush() }
            renderer.enqueue(sample)
        } else {
            if layer.status == .failed { layer.flush() }
            layer.enqueue(sample)
        }
    }

    private static func sampleBuffer(_ data: Data, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: data.count, flags: 0,
                                                 blockBufferOut: &block) == noErr, let block,
              data.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0,
                                                                   dataLength: data.count) }) == noErr
        else { return nil }
        var sample: CMSampleBuffer?
        var size = data.count
        CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                  sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
                                  sampleSizeArray: &size, sampleBufferOut: &sample)
        return sample
    }

    /// The NAL units of an Annex B packet, without their start codes.
    static func nalUnits(_ data: Data) -> [Data] {
        var units: [Data] = []
        data.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            let n = b.count
            var i = 0, start = -1
            while i + 2 < n {
                if b[i] == 0, b[i + 1] == 0, b[i + 2] == 1 {
                    // A 4-byte start code has one more zero in front, which belongs to it, not to the unit before.
                    if start >= 0 { units.append(Data(b[start ..< (b[i - 1] == 0 && i - 1 >= start ? i - 1 : i)])) }
                    i += 3
                    start = i
                } else {
                    i += 1
                }
            }
            if start >= 0, start < n { units.append(Data(b[start ..< n])) }
        }
        return units
    }
}
