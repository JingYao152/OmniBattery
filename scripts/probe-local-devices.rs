//! Local hardware probe for verifying macOS zero-TCC (`UsagePage >= 0xFF00`) vendor HID
//! enumeration, `Compx VGN Mouse 2.4G Receiver (0x3554:0xF503)` live battery/voltage/light-sleep
//! telemetry, and `UnknownDeviceInspector` response profiling on `0x1A2C:0x7FFF` (`0xFF01:0x0001`).
//!
//! Execute via Cargo example (wired to `hub-core-fork` without modifying workspace `Cargo.toml`):
//! ```bash
//! cargo run -p hub-core-fork --example probe
//! cargo run -p hub-core-fork --example probe -- --scan-ms 30000
//! ```

use std::sync::atomic::AtomicBool;

use hub_core_fork::drivers::inspector::{UnknownDeviceInspector, CAPTURE_MS};
use hub_core_fork::drivers::kysona;
use hub_core_fork::poller::classify_error;
use hub_core_fork::{DriverRegistry, Hid};

fn main() {
    let scan_ms = std::env::args()
        .collect::<Vec<_>>()
        .windows(2)
        .find_map(|w| (w[0] == "--scan-ms").then(|| w[1].parse::<u64>().ok()).flatten())
        .unwrap_or_else(|| {
            if std::env::args().any(|a| a == "--full-scan") {
                CAPTURE_MS
            } else {
                5000
            }
        });

    let registry = DriverRegistry::new();
    let mut hid = Hid::new().expect("HID backend initialization failed");
    let devices = hid.list().expect("Vendor HID enumeration failed");

    println!(
        "OmniBattery zero-TCC probe: {} vendor device(s), {} built-in drivers, {} table entries",
        devices.len(),
        registry.driver_count(),
        registry.table_entry_count()
    );

    for dev in &devices {
        assert!(dev.channels.iter().all(|c| c.is_vendor_safe()));
        if let Some(driver) = registry.detect(dev) {
            match driver.read_battery(&mut hid, dev, None) {
                Ok(r) => println!(
                    "[{:04X}:{:04X}] {} -> {}% charging={:?} voltage_mv={:?}",
                    dev.vendor_id, dev.product_id, driver.id(), r.capacity, r.charging, r.voltage_mv
                ),
                Err(e) => println!(
                    "[{:04X}:{:04X}] {} -> {:?} ({:?})",
                    dev.vendor_id,
                    dev.product_id,
                    driver.id(),
                    e,
                    classify_error(&e, true)
                ),
            }
        } else {
            let mut inspector = UnknownDeviceInspector::with_default_scale(dev.clone());
            let cancel = AtomicBool::new(false);
            let candidates = inspector
                .scan_live(&mut hid, scan_ms, &mut |_| {}, &cancel)
                .unwrap_or_default();
            println!(
                "[{:04X}:{:04X}] inspector -> {} frame(s), {} candidate(s) (kysona vendor=0x{:04X})",
                dev.vendor_id,
                dev.product_id,
                inspector.captured_frames().len(),
                candidates.len(),
                kysona::VENDOR_COMPX
            );
        }
    }
}
