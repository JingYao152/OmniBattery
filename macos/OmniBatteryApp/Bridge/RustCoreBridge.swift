import Foundation
import OmniBatteryCoreFFI

/// Swift 6 RAII wrapper around the opaque C-FFI `OmniBatteryEngine` handle exported by
/// `libomnibattery_core.a`.
///
/// - Important: All underlying `HidDevice` handles stay confined to the dedicated Rust poller
///   thread; this bridge only exchanges serialized UTF-8 JSON snapshots and control signals.
public final class RustCoreBridge: @unchecked Sendable {
    private var enginePtr: OpaquePointer?

    /// Creates and starts the native Rust background polling engine.
    ///
    /// - Parameter hostName: Localized Mac host name embedded into emitted `UnifiedSnapshot` payloads.
    public init(hostName: String = Host.current().localizedName ?? "Mac") {
        let cfg = #"{"hostName":"\#(hostName)"}"#
        self.enginePtr = cfg.withCString { ob_engine_create($0) }
    }

    deinit {
        if let ptr = enginePtr {
            ob_engine_destroy(ptr)
            enginePtr = nil
        }
    }

    /// Signals the Rust background engine to execute an immediate debounced poll cycle.
    ///
    /// - Parameter includeIDevice: When `true`, also triggers an immediate `usbmuxd` iOS/watchOS query.
    public func triggerRefresh(includeIDevice: Bool = false) {
        guard let ptr = enginePtr else { return }
        ob_engine_trigger_refresh(ptr, includeIDevice)
    }

    /// Performs a non-blocking read of the latest `UnifiedSnapshot` from the Rust engine.
    public func readSnapshot() -> UnifiedSnapshot? {
        guard let ptr = enginePtr, let raw = ob_engine_read_snapshot_json(ptr) else {
            return nil
        }
        defer { ob_string_free(raw) }
        let json = String(cString: raw)
        return try? JSONDecoder().decode(UnifiedSnapshot.self, from: Data(json.utf8))
    }
}
