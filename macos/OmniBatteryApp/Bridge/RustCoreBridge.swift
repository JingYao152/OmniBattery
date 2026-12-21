import Foundation
import OmniBatteryCoreFFI

/// Swift 6 RAII wrapper around the opaque C-FFI `OmniBatteryEngine` handle exported by
/// `libomnibattery_core.a`.
///
/// - Important: All underlying `HidDevice` handles stay confined to the dedicated Rust poller
///   thread; this bridge only exchanges serialized UTF-8 JSON snapshots and control signals.
///   Internal handle lifetime is synchronized via `NSLock` so concurrent reads and teardown
///   remain data-race-free under Swift 6 Strict Concurrency.
public final class RustCoreBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var enginePtr: OpaquePointer?

    /// Creates and starts the native Rust background polling engine.
    ///
    /// - Parameters:
    ///   - hostName: Localized Mac host name embedded into emitted `UnifiedSnapshot` payloads.
    ///   - cachePath: Optional local JSON path (`hid-cache.v1.json`) for persisting 2.4GHz HID
    ///     battery readings across restarts. Defaults to the shared App Group container path.
    public init(
        hostName: String = Host.current().localizedName ?? "Mac",
        cachePath: String? = AppGroupStore.containerURL()
            .appendingPathComponent("hid-cache.v1.json", isDirectory: false)
            .path
    ) {
        let escapedHost = Self.escapeJSONString(hostName)
        let cfg: String
        if let cachePath, !cachePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let escapedCachePath = Self.escapeJSONString(cachePath)
            cfg = #"{"hostName":"\#(escapedHost)","cachePath":"\#(escapedCachePath)"}"#
        } else {
            cfg = #"{"hostName":"\#(escapedHost)"}"#
        }
        self.enginePtr = cfg.withCString { ob_engine_create($0) }
    }

    deinit {
        lock.lock()
        let ptr = enginePtr
        enginePtr = nil
        lock.unlock()
        if let ptr {
            ob_engine_destroy(ptr)
        }
    }

    /// Signals the Rust background engine to execute an immediate debounced poll cycle.
    ///
    /// - Parameter includeIDevice: When `true`, also triggers an immediate `usbmuxd` iOS/watchOS query.
    public func triggerRefresh(includeIDevice: Bool = false) {
        lock.lock()
        let ptr = enginePtr
        lock.unlock()
        guard let ptr else { return }
        ob_engine_trigger_refresh(ptr, includeIDevice)
    }

    /// Performs a non-blocking read of the latest `UnifiedSnapshot` from the Rust engine.
    ///
    /// - Returns: Decoded `UnifiedSnapshot` from the Rust static library, or `nil` if unavailable.
    public func readSnapshot() -> UnifiedSnapshot? {
        lock.lock()
        let ptr = enginePtr
        lock.unlock()
        guard let ptr, let raw = ob_engine_read_snapshot_json(ptr) else {
            return nil
        }
        defer { ob_string_free(raw) }
        let json = String(cString: raw)
        return try? JSONDecoder().decode(UnifiedSnapshot.self, from: Data(json.utf8))
    }

    private static func escapeJSONString(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
    }
}
