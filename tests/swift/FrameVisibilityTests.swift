import Foundation

@main
enum FrameVisibilityTests {
    static func main() {
        precondition(!FrameVisibility.hasContent(Data()))
        precondition(!FrameVisibility.hasContent(Data([0, 0, 0, 255])))
        precondition(!FrameVisibility.hasContent(Data([0, 0, 0, 0])))
        precondition(!FrameVisibility.hasContent(Data([12, 12, 12, 255])))
        precondition(!FrameVisibility.hasContent(Data([255, 255, 255])))
        for channel in 0..<3 {
            var pixels = Data(repeating: 0, count: 1080 * 2340 * 4)
            pixels[pixels.count - 4 + channel] = 255
            precondition(FrameVisibility.hasContent(pixels), "Must find content even at the final pixel")
        }
        print("Frame visibility checks passed: black, alpha-only, near-black, invalid, and visible RGB frames.")
    }
}
