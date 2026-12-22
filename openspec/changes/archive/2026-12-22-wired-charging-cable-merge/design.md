# Technical Design: `wired-charging-cable-merge`

## Context
When a dual/tri-mode 2.4GHz wireless peripheral (such as `VGN F1 PRO MAX`, `VXE R1`, `Razer`, `MCHOSE`, or `ATK`) is connected to a Mac via USB-C for charging while its 2.4GHz USB receiver remains plugged in:
1. Both the wireless receiver (`dongle`, e.g. `0x3554:0xF503`) and the wired peripheral (`wired`, e.g. `0x3554:0xF506`) enumerate simultaneously on the USB HID bus with `UsagePage >= 0xFF00`.
2. Many modern OEM firmwares (including Compx `kysona` `0xFF02:0x0002`) answer battery queries directly over the wired USB-C interface (`PollOutcome::Online` with live rising `capacity`, `charging = true`, and `voltage_mv`), while the 2.4GHz receiver simultaneously reports `PollOutcome::Asleep` (`CMD_STATUS` `awake = false`) and holds its stale pre-charge reading.

## Pairing & Merge Rules

### 1. Wired vs. Receiver Classification (`hub_core_fork::cable`)
- **Tier 1 (Explicit PID Pairs)**: `KNOWN_CABLE_PAIRS` maps `(vendor_id, wired_pid)` to candidate `dongle_pid`s (supporting many-to-many families such as `0x3554:0xF506` pairing with either `0xF503` 1K receiver or `0xF505` 4K receiver).
- **Tier 2 (Explicit Model Families)**: `family_of_live(dev, driver_id)` entries with `cable == Some(true)` (wired) and `cable == Some(false)` (`!companion`, wireless receiver) sharing an identical `Family::key` (e.g. `razer:<model>`, `family:ATK N9 PRO`, `glorious:<idx>`, `tabled` `wired: true/false`).
- **Tier 3 (Same-Driver-on-Cable Handoff)**: For drivers in `SAME_DRIVER_ON_CABLE` (`Family { cable: None, companion: false }`, e.g. `kysona:3554`), a non-receiver device (`!is_wireless_receiver_name(&dev.product)`) actively reporting `charging == Some(true)` (or explicit wired naming) pairs with an attached receiver (`is_wireless_receiver_name(&dev.product)`) in the same `Family::key` **only when** there is exactly one candidate receiver and that receiver is **not** actively awake and discharging (`!(is_online && !is_asleep)`), preventing false merges when two separate physical mice are simultaneously active.

### 2. Snapshot Fold-In (`omnibattery_core::build_hid_snapshots_with_custom_rules`)
- Paired `wired` devices are absorbed into their matched `dongle` entry and never emitted as a second `UnifiedDeviceSnapshot`.
- The unified snapshot retains `id = hid_device_key(dongle)` and the receiver's `display_name` so menu-bar pins, custom user aliases, and `BatteryHistoryStore` ring buffers remain continuously bound across plug/unplug transitions.
- Telemetry selection on a paired card:
  - If `wired` has a live `Online` reading (`is_online && !is_asleep` with `last_reading: Some(w)`), the unified card uses `w`'s `capacity`, `voltage_mv` (falling back to `dongle`'s `voltage_mv` if `None`), `parts`, `PresenceState::Online`, `is_stale = false`, and `wired`'s `last_updated_unix`, with `transport = TransportKind::UsbWired` and `charging_state = Full` (`>= 100%`) or `Charging`.
  - Otherwise (charge-only wired PIDs that expose no HID battery report of their own, such as `0x3554:0xF501` or `0x3837:6009`), the unified card preserves `dongle`'s cached reading and `presence` while overriding `transport = TransportKind::UsbWired` and `charging_state = Charging` / `Full`.
- Unpaired standalone wired HID devices (`is_wired_cable_device == true` when the companion 2.4G dongle is unplugged) emit their own card with `transport = TransportKind::UsbWired`.

### 3. Post-Unplug Cache Continuity (`run_regular_hid_poll_cycle`)
- Whenever a paired `wired` device yields `PollOutcome::Online(reading)` while its matched `dongle` is present on the bus, `run_regular_hid_poll_cycle` updates the `dongle`'s `cached_readings[dongle_key].last_reading` (storing `Reading { charging: Some(false), ..reading }` while preserving `dongle`'s `is_asleep` radio status) and persists it to `HidCacheStore` under `dongle_key`.
- When the user unplugs the USB-C cable before waking the mouse on 2.4G, `dongle` immediately displays the post-charge battery percentage and millivolts in `Discharging` / `Usb24g` / `Asleep` state rather than reverting to pre-charge cache.
