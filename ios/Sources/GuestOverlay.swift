import Foundation

enum GuestOverlay {
    /// Install services may strip execute bits from non-Mach-O bundle resources.
    /// Restore the guest scripts in writable app storage, leaving the bundle alone.
    static func stage(from source: URL, to destination: URL) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if files.fileExists(atPath: destination.path) { try files.removeItem(at: destination) }
        try files.copyItem(at: source, to: destination)
        for name in ["apexd", "iptables"] {
            let script = destination.appendingPathComponent("common/system/bin/\(name)")
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        }
        return destination
    }
}
