import Foundation

/// Splits an Annex B video stream (NAL units separated by 00 00 01 / 00 00 00 01 start codes)
/// and tells parameter sets apart from picture data. Pure Swift, unit tested.
enum AnnexB {
    enum Codec { case h264, hevc }

    /// NAL unit payloads (start codes removed), in order.
    static func split(_ data: UnsafeRawBufferPointer) -> [UnsafeRawBufferPointer] {
        let n = data.count
        guard n > 3, let base = data.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return [] }
        var units: [UnsafeRawBufferPointer] = []
        var i = 0
        var start = -1
        while i + 2 < n {
            if base[i] == 0, base[i + 1] == 0, base[i + 2] == 1 {
                if start >= 0 {
                    var end = i
                    if end > start, base[end - 1] == 0 { end -= 1 } // 4-byte start code
                    if end > start { units.append(UnsafeRawBufferPointer(start: base + start, count: end - start)) }
                }
                i += 3
                start = i
            } else {
                i += 1
            }
        }
        if start >= 0, start < n { units.append(UnsafeRawBufferPointer(start: base + start, count: n - start)) }
        return units
    }

    static func type(of nal: UnsafeRawBufferPointer, codec: Codec) -> Int {
        guard let first = nal.first else { return -1 }
        switch codec {
        case .h264: return Int(first & 0x1f)
        case .hevc: return Int((first >> 1) & 0x3f)
        }
    }

    /// SPS/PPS (H.264) or VPS/SPS/PPS (HEVC): needed to build the decoder's format description.
    static func isParameterSet(_ type: Int, codec: Codec) -> Bool {
        switch codec {
        case .h264: return type == 7 || type == 8
        case .hevc: return type == 32 || type == 33 || type == 34
        }
    }

    static func isKeyframe(_ type: Int, codec: Codec) -> Bool {
        switch codec {
        case .h264: return type == 5
        case .hevc: return (16...21).contains(type)
        }
    }
}
