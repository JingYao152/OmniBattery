# Technical Design: `cold-start-asleep-cache`

## 1. Architecture Overview
This change introduces two cohesive capabilities across the Rust C-FFI core (`crates/omnibattery-core`) and the Swift 6 Apple HIG frontend (`macos/`):

1. **Cross-Restart Atomic 2.4G HID Cache (`hid-cache.v1.json`)**:
   - Persists the latest verified `hub_core_fork::Reading` per stable `hid_device_key` inside the shared App Group container (`group.com.jingyao.omnibattery/hid-cache.v1.json`).
   - Eliminates cold-start blindness after app updates, reboots, or relaunches when a 2.4G mouse/keyboard was previously seen awake.
2. **Cold-Start Light-Sleep Placeholder Model (`hasKnownReading: false`)**:
   - Covers the first-ever cold start (or cleared cache) where a known 2.4G receiver responds with `PollOutcome::Asleep` before any awake reading has ever been captured.
   - Surfaces the connected receiver immediately in `snapshot.v1.json`, `MenuBarExtra`, and `WidgetKit` without faking a battery percentage or triggering false `0%` low-battery alarms.

## 2. Rust Core Design (`crates/omnibattery-core`)

### 2.1 `hid_cache.rs` Persistent Store
- Schema (`version: 1`, `#[serde(rename_all = "camelCase")]`):
  ```json
  {
    "version": 1,
    "devices": {
      "hid:3554:f503": {
        "reading": { "capacity": 84, "charging": false, "voltageMv": 4030 },
        "vendorId": 13652,
        "productId": 62723,
        "productName": "VGN Mouse 2.4G Receiver",
        "driverId": "kysona",
        "updatedAtMs": 1797838900000
      }
    }
  }
  ```
- **Warm-Start Load (`HidCacheStore::load`)**:
  - Reads JSON from `cache_path` if configured and present.
  - Verifies `version == 1`; if the file does not exist, cannot be opened, has an unsupported version, or contains corrupted JSON, silently falls back to an empty in-memory store with zero panics.
  - Prepopulates `cached_readings` entries with `last_reading: Some(entry.reading)`, `is_asleep: true`, `is_online: false` (actual online/asleep/awake state is immediately refreshed on the first HID poll pass) and restores each device's `last_updated_unix = updated_at_ms / 1000`.
- **Atomic Flush with Change/Throttle Gating (`HidCacheStore::record_reading`)**:
  - Triggered only on `PollOutcome::Online(reading)`.
  - Writes to disk only when the device is new, `capacity`/`charging`/`voltage_mv`/`parts`/`product_name`/`driver_id` changed, or at least `60_000 ms` (`CACHE_FLUSH_MIN_INTERVAL_MS`) elapsed since the last flush for that device.
  - Creates parent directory if missing, writes to a unique same-directory temporary file (`.hid-cache.v1.json.<pid>.<seq>.tmp`), syncs/closes the file, and atomically replaces the target via `std::fs::rename`.

### 2.2 `EngineConfigPayload` & `UnifiedDeviceSnapshot`
- `EngineConfigPayload` adds `#[serde(default, rename = "cachePath")] pub cache_path: Option<String>`.
- `UnifiedDeviceSnapshot` adds:
  ```rust
  #[serde(default = "default_true", rename = "hasKnownReading")]
  pub has_known_reading: bool,
  ```
- `build_hid_snapshots_from_cache` (and timestamp-aware `build_hid_snapshots_with_timestamps`):
  - If `cached.last_reading` is `Some(reading)`: emits `has_known_reading: true`, retaining existing capacity/voltage/parts/wired-companion merging and using the device's real `last_updated_unix` when available.
  - Else if `cached.is_online && cached.is_asleep`: emits a cold-start light-sleep placeholder:
    - `has_known_reading: false`
    - `capacity_pct: 0`
    - `voltage_mv: None`
    - `parts: None`
    - `charging_state: ChargingState::Unknown`
    - `charging_confirmed_at_unix: None`
    - `presence: PresenceState::Asleep`
    - `last_updated_unix: now_unix`
    - `is_stale: false`
    - `display_name`: prefers USB product name (incorporating non-duplicate manufacturer prefix when informative, or clean product string), falling back to driver/VID:PID label.

## 3. Swift 6 Bridge & Apple HIG Design (`macos/`)

### 3.1 Backward-Compatible Model (`UnifiedBatteryModels.swift`)
- Add `public var hasKnownReading: Bool = true` to `UnifiedDeviceSnapshot`.
- Provide an explicit `public init(...)` with `hasKnownReading: Bool = true` as the trailing default parameter so all existing call sites compile unchanged.
- Implement custom `init(from decoder: Decoder)` decoding `hasKnownReading = try container.decodeIfPresent(Bool.self, forKey: .hasKnownReading) ?? true` so pre-existing `snapshot.v1.json` payloads decode seamlessly.

### 3.2 App Group Cache Path Injection (`RustCoreBridge.swift`)
- Construct `EngineConfigPayload` JSON with `JSONSerialization` (or escaped fields) passing:
  - `hostName`
  - `cachePath`: `AppGroupStore.containerURL().appendingPathComponent("hid-cache.v1.json").path` (overridable via `cachePath: String?` init parameter so unit tests stay isolated).

### 3.3 P0 Low-Battery False-Alarm Guard & HIG Rendering
Every low-battery, tint, readout, and sort branch must gate on `device.hasKnownReading`:
- **Alert & Filter Exemption**:
  - `MenuBarPopoverView.lowBatteryCount` filters `$0.hasKnownReading`.
  - `OmniBatteryApp.MenuBarStatusLabel.lowestAlertDevice` filters `$0.hasKnownReading`.
  - `DeviceFilterCategory.lowBattery.matches` requires `device.hasKnownReading`.
  - `BatteryDashboardStore` low-battery urgency sort requires `hasKnownReading`, and `mergeAndDeduplicate` prefers a known reading over an unknown placeholder.
  - `OmniBatteryWidget` `availabilitySortRank` places `!device.hasKnownReading` below active known readings (`rank = 2`) so a `0%` placeholder never outranks a genuinely low-battery device in `lowestBatteryFirst`.
  - `PinnedMenuBarStatusController` renders `" —"` in `.secondaryLabelColor` instead of `" 0%"` in `.systemRed`.
- **Visual Design Tokens & Components**:
  - `AppleDesignTokens.batteryTint(..., hasKnownReading: Bool = true)` returns `.secondary` whenever `!hasKnownReading`.
  - `AppleDesignTokens.statusDescription(for:)` returns `"已连接接收器 · 浅休眠待唤醒"` when `!device.hasKnownReading`.
  - `AppleBatteryRingGauge`: when `!device.hasKnownReading`, renders `progress = 0`, neutral track `Color.secondary.opacity(0.25)`, muted center glyph, and bottom-right `moon.zzz.fill` badge.
  - `AppleBatteryCapsuleBar`: accepts `hasKnownReading: Bool = true`; when `false`, renders `0` fill over a neutral `Color.secondary.opacity(0.25)` capsule track.
  - `AppleGlassDeviceCard`, `MenuBarPopoverView` 4-ring strip, and `OmniBatteryWidget` (Small/Medium/Large): render `"—"` with `.contentTransition(.numericText())` instead of `"0%"` and display the `"已连接接收器 · 浅休眠待唤醒"` status pill with `moon.zzz.fill`.

## 4. Verification Strategy
- Rust unit tests: cold-start asleep placeholder emission, atomic cache write + restart hydration, corrupt/missing cache graceful fallback, write throttling & change detection, backward-compatible `hasKnownReading` JSON decoding.
- Swift 6 unit checks: legacy `snapshot.v1.json` decoding without `hasKnownReading`, `lowBatteryCount` / `lowestAlertDevice` / `batteryTint` / `DeviceFilterCategory.lowBattery` / `mergeAndDeduplicate` exemption tests.
- Full 6-gate presubmit (`./scripts/verify-all.sh`) + `openspec validate --all --strict`.
- Live touchless macOS validation on Mac mini M4: reinstall `~/Applications/OmniBattery.app` via `./scripts/install-local.sh` and confirm `0x3554:0xF503` appears in `snapshot.v1.json` with `"presence": "asleep"` and `"hasKnownReading": false`.
