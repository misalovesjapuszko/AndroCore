import Foundation

@main
enum GuestOverlayTests {
    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let source = root.appendingPathComponent("bundle/rom-overlay")
        let bin = source.appendingPathComponent("common/system/bin")
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["apexd", "iptables"] {
            let path = bin.appendingPathComponent(name)
            try Data("#!/system/bin/sh\nexit 0\n".utf8).write(to: path)
            try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path.path)
        }
        let destination = root.appendingPathComponent("Documents/neo/overlay")
        for _ in 0..<2 {
            _ = try GuestOverlay.stage(from: source, to: destination)
            for name in ["apexd", "iptables"] {
                let original = bin.appendingPathComponent(name)
                let staged = destination.appendingPathComponent("common/system/bin/\(name)")
                let before = try files.attributesOfItem(atPath: original.path)[.posixPermissions] as! NSNumber
                let after = try files.attributesOfItem(atPath: staged.path)[.posixPermissions] as! NSNumber
                precondition(before.intValue == 0o644, "Bundle must stay unchanged")
                precondition(after.intValue == 0o755, "Guest startup scripts must be executable")
                let originalData = try Data(contentsOf: original)
                let stagedData = try Data(contentsOf: staged)
                precondition(originalData == stagedData)
            }
        }
        print("Overlay checks passed: stripped permissions restored, source preserved, repeat staging works.")
    }
}
