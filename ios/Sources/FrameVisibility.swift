import Foundation

enum FrameVisibility {
    /// Ignore empty/near-black buffers until Android has drawn actual content.
    static func hasContent(_ rgba: Data) -> Bool {
        guard !rgba.isEmpty, rgba.count.isMultiple(of: 4) else { return false }
        return rgba.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for offset in stride(from: 0, to: bytes.count, by: 4) {
                if bytes[offset] > 12 || bytes[offset + 1] > 12 || bytes[offset + 2] > 12 {
                    return true
                }
            }
            return false
        }
    }
}
