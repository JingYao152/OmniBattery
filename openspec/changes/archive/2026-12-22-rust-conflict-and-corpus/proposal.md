# Proposal: Read-Only Vendor HID Process Conflict Diagnostics & Malformed-Frame Fuzz Corpus

## Why
When official vendor suites (Logitech G Hub, Razer Synapse, Corsair iCUE, SteelSeries GG) hold vendor HID interfaces, 2.4GHz battery polls can time out silently without telling the user why; additionally, deterministic malformed/truncated report corpus tests harden all 37 drivers + 188 table entries offline without physical hardware.

## What Changes
- Wire `hub_core_fork::platform::processes` read-only vendor conflict matching into `omnibattery-core` snapshot serialization via an optional `#[serde(default, skip_serializing_if = "Option::is_none")] pub conflict_process: Option<String>` field (preserving frozen C-FFI ABI and existing Swift `Codable` decoding).
- Add a deterministic malformed/truncated/out-of-range HID report test corpus across `hub-core-fork` drivers and table entries ensuring zero panics.
