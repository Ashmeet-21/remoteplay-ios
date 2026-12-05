import AVFoundation
import CoreMedia
import UIKit

/// Turns the console's encoded frames into pictures on screen with the least delay we can get:
/// Annex B -> length-prefixed sample -> AVSampleBufferDisplayLayer, which decodes in hardware
/// (VideoToolbox) and shows each frame as soon as it is decoded ("display immediately", no clock).
final class VideoRenderer {
    let layer = AVSampleBufferDisplayLayer()
    private let codec: AnnexB.Codec
    private var format: CMVideoFormatDescription?
    private var params: [Int: Data] = [:]      // latest SPS/PPS/VPS by NAL type
    private var waitingForKeyframe = true

    // stats (read on the main thread through `takeStats`)
    private let statsLock = NSLock()
    private var framesShown = 0
    private var framesDropped = 0
    private var bytes = 0

    init(hevc: Bool) {
        codec = hevc ? .hevc : .h264
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor.black.cgColor
        // We decide when a frame is shown, not a timebase
        layer.preventsDisplaySleepDuringVideoPlayback = true
    }

    private var renderer: AVSampleBufferVideoRenderer { layer.sampleBufferRenderer }

    /// Called on libchiaki's video thread. Returns false when a keyframe is needed.
    func push(_ data: UnsafeRawBufferPointer, framesLost: Int32) -> Bool {
        statsLock.lock(); bytes += data.count; if framesLost > 0 { framesDropped += Int(framesLost) }; statsLock.unlock()

        if renderer.status == .failed {
            Log.shared.write(.warning, "video renderer failed: \(renderer.error?.localizedDescription ?? "?"), flushing")
            renderer.flush()
            waitingForKeyframe = true
            return false
        }

        var picture = Data()
        var keyframe = false
        var paramsChanged = false
        for nal in AnnexB.split(data) {
            let t = AnnexB.type(of: nal, codec: codec)
            if AnnexB.isParameterSet(t, codec: codec) {
                let d = Data(nal)
                if params[t] != d { params[t] = d; paramsChanged = true }
                continue
            }
            if AnnexB.isKeyframe(t, codec: codec) { keyframe = true }
            var len = UInt32(nal.count).bigEndian
            picture.append(Data(bytes: &len, count: 4))
            picture.append(contentsOf: nal)
        }
        if paramsChanged { format = makeFormat() }
        guard let format, !picture.isEmpty else { return true }
        if waitingForKeyframe {
            guard keyframe else { return true } // P-frames before the first keyframe can't be decoded
            waitingForKeyframe = false
        }
        guard let sample = makeSample(picture, format: format) else { return false }
        renderer.enqueue(sample)
        statsLock.lock(); framesShown += 1; statsLock.unlock()
        return true
    }

    func setView(_ mode: ViewMode) {
        switch mode {
        case .normal: layer.videoGravity = .resizeAspect
        case .stretch: layer.videoGravity = .resize
        case .zoom: layer.videoGravity = .resizeAspectFill
        }
    }

    func reset() {
        renderer.flush(removingDisplayedImage: true, completionHandler: nil)
        waitingForKeyframe = true
    }

    /// Frames and bytes since the last call (for the stats overlay).
    func takeStats() -> (frames: Int, dropped: Int, bytes: Int) {
        statsLock.lock(); defer { framesShown = 0; framesDropped = 0; bytes = 0; statsLock.unlock() }
        return (framesShown, framesDropped, bytes)
    }

    // MARK: - CoreMedia plumbing

    private func makeFormat() -> CMVideoFormatDescription? {
        let order = codec == .h264 ? [7, 8] : [32, 33, 34]
        let sets = order.compactMap { params[$0] }
        guard sets.count == order.count else { return nil }
        var desc: CMVideoFormatDescription?
        let status: OSStatus = withPointers(sets) { ptrs, sizes in
            switch codec {
            case .h264:
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: sets.count, parameterSetPointers: ptrs,
                    parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &desc)
            case .hevc:
                return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                    allocator: nil, parameterSetCount: sets.count, parameterSetPointers: ptrs,
                    parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &desc)
            }
        }
        if status != noErr { Log.shared.write(.error, "video format from parameter sets failed: \(status)") }
        else if let desc {
            let d = CMVideoFormatDescriptionGetDimensions(desc)
            Log.shared.write(.info, "video format: \(codec == .h264 ? "H.264" : "HEVC") \(d.width)x\(d.height)")
        }
        return desc
    }

    private func withPointers<R>(_ sets: [Data], _ body: ([UnsafePointer<UInt8>], [Int]) -> R) -> R {
        // Copy into stable buffers for the C call
        let buffers = sets.map { d -> UnsafeMutablePointer<UInt8> in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: d.count)
            d.copyBytes(to: p, count: d.count)
            return p
        }
        defer { buffers.forEach { $0.deallocate() } }
        return body(buffers.map { UnsafePointer($0) }, sets.map(\.count))
    }

    private func makeSample(_ picture: Data, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        let size = picture.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: size,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: size, flags: 0,
                                                 blockBufferOut: &block) == kCMBlockBufferNoErr, let block else { return nil }
        let copied = picture.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: size)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }
        var sample: CMSampleBuffer?
        var sampleSize = size
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
                                        sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize,
                                        sampleBufferOut: &sample) == noErr, let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}
