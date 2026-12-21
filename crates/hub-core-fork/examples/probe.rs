//! Local hardware probe verifying macOS zero-TCC (`UsagePage >= 0xFF00`) vendor HID enumeration,
//! live battery/voltage/light-sleep reading on `Compx VGN Mouse 2.4G Receiver (0x3554:0xF503)`,
//! and `UnknownDeviceInspector` response probing on `0x1A2C:0x7FFF` (`0xFF01:0x0001`).
//!
//! Run via:
//! `cargo run -p hub-core-fork --example probe`
//! `cargo run -p hub-core-fork --example probe -- --scan-ms 30000`

use std::sync::atomic::AtomicBool;

use hub_core_fork::drivers::inspector::{UnknownDeviceInspector, CAPTURE_MS};
use hub_core_fork::drivers::{kysona, Driver};
use hub_core_fork::poller::classify_error;
use hub_core_fork::{DriverRegistry, Hid};

fn parse_scan_ms() -> u64 {
    let args: Vec<String> = std::env::args().collect();
    for pair in args.windows(2) {
        if pair[0] == "--scan-ms" {
            if let Ok(ms) = pair[1].parse::<u64>() {
                return ms;
            }
        }
    }
    if args.iter().any(|a| a == "--full-scan") {
        CAPTURE_MS
    } else {
        5000
    }
}

fn hex_str(bytes: &[u8]) -> String {
    bytes
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect::<Vec<_>>()
        .join(" ")
}

fn main() {
    let scan_ms = parse_scan_ms();
    let registry = DriverRegistry::new();
    println!(
        "=== OmniBattery Lane A Zero-TCC Vendor HID Probe (drivers={}, table_entries={}, scan_ms={}) ===",
        registry.driver_count(),
        registry.table_entry_count(),
        scan_ms
    );

    let mut hid = match Hid::new() {
        Ok(h) => h,
        Err(err) => {
            eprintln!("[ERROR] Failed to initialize HID backend: {err}");
            std::process::exit(1);
        }
    };

    let devices = match hid.list() {
        Ok(d) => d,
        Err(err) => {
            eprintln!("[ERROR] Failed to enumerate vendor HID devices: {err}");
            std::process::exit(1);
        }
    };

    println!(
        "Discovered {} logical device(s) exposing Vendor-Defined HID pages (>= 0xFF00):",
        devices.len()
    );

    for dev in &devices {
        // Double-check zero-TCC invariant on every enumerated channel.
        assert!(
            dev.channels.iter().all(|c| c.is_vendor_safe()),
            "invariant violated: non-vendor HID usage page leaked into enumeration"
        );

        let matched = registry.detect(dev);
        println!(
            "\n- [{:04X}:{:04X}] product={:?} manufacturer={:?} serial={:?} driver={}",
            dev.vendor_id,
            dev.product_id,
            dev.product,
            dev.manufacturer,
            dev.serial,
            matched.map(|d| d.id()).unwrap_or("<unmatched>")
        );
        for ch in &dev.channels {
            println!(
                "    channel: usage_page=0x{:04X} usage=0x{:04X} interface={} path={}",
                ch.usage_page,
                ch.usage,
                ch.interface,
                ch.path_str()
            );
        }

        if let Some(driver) = matched {
            // Extra raw diagnostics for Compx/VGN 0x3554:0xF503 receiver.
            if dev.vendor_id == kysona::VENDOR_COMPX && dev.product_id == 0xF503 {
                if let Some(cmd_ch) = dev.find_channel(kysona::USAGE_PAGE_CMD, Some(kysona::USAGE_CMD)) {
                    let path = cmd_ch.path.as_c_str();
                    let _ = hid.acquire(path);
                    let _ = hid.read_queued(path);
                    if hid.write(path, &kysona::STATUS_REQUEST).is_ok() {
                        if let Ok(frame) = hid.read(path, 500) {
                            if !frame.is_empty() {
                                println!(
                                    "    [raw CMD_STATUS 0x08 0x03] len={} hex=[{}] awake={:?}",
                                    frame.len(),
                                    hex_str(&frame),
                                    kysona::parse_status_reply(&frame)
                                );
                            }
                        }
                    }
                    match hid.write(path, &kysona::BATTERY_REQUEST) {
                        Ok(n) => {
                            let mut got = None;
                            for _ in 0..5 {
                                if let Ok(frame) = hid.read(path, 200) {
                                    if !frame.is_empty() {
                                        got = Some(frame);
                                        break;
                                    }
                                }
                            }
                            if let Some(frame) = got {
                                println!(
                                    "    [raw BATTERY 0x08 0x04]    wrote={} len={} hex=[{}] parsed={:?}",
                                    n,
                                    frame.len(),
                                    hex_str(&frame),
                                    kysona::parse_battery_reply(&frame)
                                );
                            } else {
                                println!(
                                    "    [raw BATTERY 0x08 0x04]    wrote={} reply=<timeout/no-frame (mouse napping)>",
                                    n
                                );
                            }
                        }
                        Err(e) => println!("    [raw BATTERY 0x08 0x04]    write_err={e}"),
                    }
                }
            }

            match driver.read_battery(&mut hid, dev, None) {
                Ok(reading) => {
                    println!(
                        "    [LIVE READ] driver={} capacity={}% charging={:?} voltage_mv={:?} parts={:?}",
                        driver.id(),
                        reading.capacity,
                        reading.charging,
                        reading.voltage_mv,
                        reading.parts
                    );
                }
                Err(err) => {
                    let outcome = classify_error(&err, true);
                    println!(
                        "    [LIVE READ] driver={} error={:?} classified={:?}",
                        driver.id(),
                        err,
                        outcome
                    );
                }
            }
        } else {
            for ch in &dev.channels {
                let p = ch.path.as_c_str();
                let open_ok = hid.acquire(p).is_ok();
                let feat0 = if open_ok {
                    hid.get_feature_report_keeping_handle(p, 0, 64)
                        .map(|b| hex_str(&b))
                } else {
                    Err("open failed".into())
                };
                let ping_res = if open_ok {
                    hid.write_keeping_handle(p, &[0u8; 17])
                } else {
                    Err("open failed".into())
                };
                println!(
                    "    [probe 0x{:04X}:0x{:04X}] open={} feat0={:?} ping17={:?}",
                    ch.usage_page, ch.usage, open_ok, feat0, ping_res
                );
            }
            println!(
                "    [INSPECTOR] Running UnknownDeviceInspector on >=0xFF00 channels for {}ms...",
                scan_ms
            );
            let mut inspector = UnknownDeviceInspector::with_default_scale(dev.clone());
            let cancel = AtomicBool::new(false);
            match inspector.scan_live(&mut hid, scan_ms, &mut |_| {}, &cancel) {
                Ok(candidates) => {
                    let frames = inspector.captured_frames();
                    println!(
                        "    [INSPECTOR] Captured {} distinct frame(s), {} candidate byte(s):",
                        frames.len(),
                        candidates.len()
                    );
                    for f in frames {
                        println!(
                            "      frame: page=0x{:04X} usage=0x{:04X} kind={:?} report_id=0x{:02X} count={} len={} hex=[{}]",
                            f.usage_page, f.usage, f.report_kind, f.report_id, f.count, f.bytes.len(), f.hex
                        );
                    }
                    for c in candidates.iter().take(10) {
                        println!(
                            "      candidate: page=0x{:04X} usage=0x{:04X} kind={:?} id=0x{:02X} offset={} raw=0x{:02X} ({}%) changed={}",
                            c.usage_page, c.usage, c.report_kind, c.report_id, c.byte_offset, c.raw_value, c.percent, c.changed_from_baseline
                        );
                    }
                }
                Err(err) => {
                    println!("    [INSPECTOR] scan failed: {err}");
                }
            }
        }
    }

    // Confirm Driver::id trait usage for compiler hygiene.
    let _ = kysona::Kysona.id();
}
