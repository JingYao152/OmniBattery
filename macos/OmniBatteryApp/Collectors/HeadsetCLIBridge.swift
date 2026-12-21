import Foundation

/// Process-isolated external CLI bridge for user-installed `headsetcontrol` (GPL-3.0).
/// Never bundled or linked into OmniBattery; invokes `/opt/homebrew/bin/headsetcontrol -o json`
/// only when opted in by the user.
public actor HeadsetCLIBridge {
    public static let defaultBinaryPaths = [
        "/opt/homebrew/bin/headsetcontrol",
        "/usr/local/bin/headsetcontrol",
    ]

    public init() {}

    public func detectInstalledBinary() -> URL? {
        for path in Self.defaultBinaryPaths where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }
}
