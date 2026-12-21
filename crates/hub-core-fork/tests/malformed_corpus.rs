//! Deterministic malformed, truncated, out-of-bounds, and bad-checksum HID report fuzz corpus
//! covering every built-in `hub-core-fork` driver and every declarative `table::devices()` entry.
//!
//! Guarantees 100% zero `panic!` across 0-byte empty frames, `1..=65`-byte truncated frames,
//! oversized/90-byte frames, `> 100` out-of-range battery bytes, and corrupted checksum frames.

use std::ffi::{CStr, CString};

use hub_core_fork::device::test_device;
use hub_core_fork::drivers::{
    akko, atk_holtek, atk_serial, audeze, barracuda_x, beken, bitmouse, bloody, bytech, bytech_8k,
    cherry, compx, controllers, corsair_nxp, darmoshark, elecom, gearhub, generic, hidpp, inzone,
    keychron, kraken_serial, kysona, lightspeed, logitech_f2, mchose, mchose_mouse, msi_gm41,
    nintendo, playstation, pulse3d, rapoo, razer, rog_omni, sinowealth, table, tabled,
    turtle_beach, yjx, zowie, DriverRegistry,
};
use hub_core_fork::{Channel, Profile, Reading, Res};

/// Deterministic xorshift64 PRNG so every test run exercises the exact same byte corpus.
struct XorShift64(u64);

impl XorShift64 {
    const fn new(seed: u64) -> Self {
        Self(seed)
    }

    fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }

    fn fill_vec(&mut self, len: usize) -> Vec<u8> {
        let mut buf = Vec::with_capacity(len);
        for _ in 0..len {
            buf.push((self.next_u64() & 0xff) as u8);
        }
        buf
    }
}

/// Generates a deterministic corpus covering:
/// - 0-byte empty frame
/// - every truncated length `1..=65` (all-0x00, all-0xFF, all-101, all-254, and PRNG variants)
/// - 90-byte / 91-byte / 128-byte frames for long feature reports (e.g. Razer 90-byte reports)
fn build_malformed_corpus() -> Vec<Vec<u8>> {
    let mut frames = Vec::new();
    let mut rng = XorShift64::new(0x0B0B_CAFE_DEAD_BEEF);

    // 0-byte empty frame.
    frames.push(Vec::new());

    // Every length 1..=65 plus extended report sizes.
    let lengths: Vec<usize> = (1..=65).chain([90, 91, 128]).collect();
    for len in lengths {
        frames.push(vec![0x00; len]);
        frames.push(vec![0xFF; len]); // >100 out-of-bounds battery byte everywhere
        frames.push(vec![101; len]); // boundary >100 battery byte
        frames.push(vec![254; len]); // near-max >100 battery byte
        frames.push(rng.fill_vec(len));
        frames.push(rng.fill_vec(len));
    }

    // Targeted malformed magic headers with out-of-range battery bytes and broken checksums.
    let targeted: &[&[u8]] = &[
        // Compx 0x13 with wrong trailing checksum and >100 battery
        &[0x13, 0x4a, 0x01, 0x00, 0x02, 150, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00],
        // Kysona 0x08 0x04 with >100 battery
        &[0x08, 0x04, 0, 0, 0, 0, 200, 0, 0x0f, 0xc8, 0, 0, 0, 0, 0, 0, 0],
        // Keychron 0x52 with >100 battery
        &[0x52, 101, 0x01, 0x00, 0x01, 0, 0, 0],
        &[0x52, 255, 0x01, 0x00, 0x00, 0, 0, 0],
        // Bytech 8K valid header 0x09 0x66 with wrong checksum
        &[0x09, 0x66, 0x01, 0x01, 0x04, 0xfe, 0x05, 80, 0x00, 0x00, 0x00],
        // MCHOSE mouse inverted report 0x11 with >100 inverted battery
        &[0x11, 0x06 ^ 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 150u8 ^ 0xff, 0x01 ^ 0xff],
        // HID++ short & long error / reply headers truncated
        &[0x10, 0x01, 0x8f, 0x05, 0x1a, 0x05],
        &[0x11, 0xff, 0x05, 0x1a, 200, 0x00, 0x03],
        // Barracuda X RACE frame with truncated length field
        &[0x01, 0x80, 0x30, 0x50, 0x49, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xff, 0xff],
        &[0x02, 0x30, 0x50, 0x49, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xff, 0xff],
        // Pulse 3D status header 0xB0 with >100 level
        &[0xb0, 0x00, 0x00, 150, 0x01, 0x00, 0x00, 0x00],
        // Kraken serial header with >100 level
        &[
            0x04, 0x0e, 0x1c, 0x01, 0xf3, 0xff, 0x00, 0x02, 0x20, 0x24, 0x01, 0x0e, 0xb6, 150,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        ],
    ];
    for frame in targeted {
        frames.push(frame.to_vec());
    }

    frames
}

fn assert_valid_reading(reading: Reading, context: &str) {
    assert!(
        reading.capacity <= 100,
        "{context} emitted out-of-range capacity {}",
        reading.capacity
    );
}

#[test]
fn all_builtin_driver_parsers_survive_malformed_corpus_without_panic() {
    let corpus = build_malformed_corpus();
    let generic_profiles = [
        Profile {
            usage_page: 0xff00,
            usage: Some(0x0001),
            report_kind: "input".to_string(),
            report_id: 0x00,
            read_length: 8,
            trigger: None,
            byte_offset: 0,
            scale_min: 0.0,
            scale_max: 100.0,
        },
        Profile {
            usage_page: 0xff00,
            usage: None,
            report_kind: "feature".to_string(),
            report_id: 0x04,
            read_length: 64,
            trigger: None,
            byte_offset: 64,
            scale_min: 100.0,
            scale_max: 100.0, // degenerate zero-span scale
        },
        Profile {
            usage_page: 0xff01,
            usage: None,
            report_kind: "input".to_string(),
            report_id: 0x01,
            read_length: 128,
            trigger: None,
            byte_offset: 200, // beyond frame length
            scale_min: 100.0,
            scale_max: 0.0, // inverted scale
        },
    ];

    let mut pulse_state = None;

    for frame in &corpus {
        if let Some(akko::Reply::Level(r)) = akko::parse_reply(frame) {
            assert_valid_reading(r, "akko");
        }
        if let Some(atk_holtek::Reply::Level(r)) = atk_holtek::parse_reply(frame) {
            assert_valid_reading(r, "atk_holtek");
        }
        let atk_slice = atk_serial::find_reply(frame, [0x01, 0x02]);
        if let Some(r) = atk_serial::parse_battery(atk_slice) {
            assert_valid_reading(r, "atk_serial");
        }
        if let Some(r) = atk_serial::parse_battery(Some(frame)) {
            assert_valid_reading(r, "atk_serial direct");
        }
        let _ = audeze::parse_reports(std::slice::from_ref(frame));
        let _ = audeze::parse_reports(&[]);

        for pid in [0x0550u16, 0x0552, 0x0536] {
            let r1 = barracuda_x::reply_in(pid, frame, barracuda_x::answers(0x06, 0x01));
            let _ = barracuda_x::custom_value(r1);
            let r2 = barracuda_x::reply_in(pid, frame, barracuda_x::custom_answer(0x01));
            let _ = barracuda_x::custom_value(r2);
        }
        let _ = barracuda_x::custom_value(Some(frame));

        if let Some(r) = beken::parse_frame(frame, 0x0001) {
            assert_valid_reading(r, "beken");
        }
        let _ = bitmouse::parse_reply(frame, 0x01);
        let _ = bloody::parse_status(frame);
        if let Some(r) = bytech::parse_reply(frame) {
            assert_valid_reading(r, "bytech");
        }
        let _ = bytech_8k::valid(frame);
        if let Some(r) = bytech_8k::parse_frame(frame) {
            assert_valid_reading(r, "bytech_8k");
        }
        let _ = cherry::parse_online(frame);
        let _ = cherry::parse_battery(frame, 0x01);
        if let Some(compx::Parsed::Reading(r)) = compx::parse_frame(frame) {
            assert_valid_reading(r, "compx");
        }

        // Controllers suite
        for pid in [0x0001u16, 0x0002, 0x0003] {
            if let Some(r) = controllers::parse_flydigi(frame, pid) {
                assert_valid_reading(r, "controllers::flydigi");
            }
        }
        let _ = controllers::parse_flydigi_dock(frame);
        let _ = controllers::parse_device_type(frame);
        if let Some(r) = controllers::parse_ultimate2(frame) {
            assert_valid_reading(r, "controllers::ultimate2");
        }
        if let Some(r) = controllers::parse_8bitdo(frame) {
            assert_valid_reading(r, "controllers::8bitdo");
        }
        let _ = controllers::parse_steam_2015(frame);
        if let Some(r) = controllers::parse_steam_2026(frame) {
            assert_valid_reading(r, "controllers::steam_2026");
        }
        if let Some(r) = controllers::parse_shield(frame) {
            assert_valid_reading(r, "controllers::shield");
        }
        if let Some(r) = controllers::parse_luna(frame) {
            assert_valid_reading(r, "controllers::luna");
        }
        if let Some(r) = controllers::parse_sinput(frame) {
            assert_valid_reading(r, "controllers::sinput");
        }

        if let Some(r) = corsair_nxp::parse_battery(frame) {
            assert_valid_reading(r, "corsair_nxp");
        }
        if let Some(r) = darmoshark::parse_reply(frame) {
            assert_valid_reading(r, "darmoshark");
        }
        if let Some(r) = elecom::parse_report(frame) {
            assert_valid_reading(r, "elecom");
        }
        for kind in [gearhub::Kind::Mouse, gearhub::Kind::Keyboard] {
            if let Some(gearhub::Reply::Level(r)) = gearhub::parse_reply(frame, kind) {
                assert_valid_reading(r, "gearhub");
            }
        }
        for profile in &generic_profiles {
            if let Some(r) = generic::frame_to_reading(frame, profile) {
                assert_valid_reading(r, "generic");
            }
        }

        let _ = hidpp::reply_to(frame, 0x01, 0x05, 0x01, 0x0a);
        assert_valid_reading(hidpp::parse_unified(frame), "hidpp::parse_unified");
        assert_valid_reading(hidpp::parse_status(frame), "hidpp::parse_status");
        assert_valid_reading(hidpp::parse_voltage(frame), "hidpp::parse_voltage");
        let _ = hidpp::identity_from_info(frame);

        let _ = inzone::parse_reply(frame, 0x0001);
        let _ = inzone::parse_headset(frame, 0x0001);

        if let Some(r) = keychron::parse_feature_reply(frame) {
            assert_valid_reading(r, "keychron");
        }
        if let Some(r) = kraken_serial::parse_status(frame) {
            assert_valid_reading(r, "kraken_serial");
        }

        let _ = kysona::parse_status_reply(frame);
        let _ = kysona::parse_battery_reply(frame);
        for tenths in [false, true] {
            if let Some(r) = kysona::parse_frame(frame, tenths) {
                assert_valid_reading(r, "kysona");
            }
        }
        let _ = kysona::parse_status(frame);

        let _ = lightspeed::parse_pairing(frame);
        let _ = lightspeed::parse_name(frame);
        let _ = lightspeed::reply_to(frame, 0x01);

        let _ = logitech_f2::reply_to(frame, 0x05, 0x01);
        if let Some(r) = logitech_f2::parse_battery(frame) {
            assert_valid_reading(r, "logitech_f2");
        }

        if let Some(r) = mchose::parse_frame(frame) {
            assert_valid_reading(r, "mchose");
        }
        if let Some(mchose_mouse::Reply::Reading(r)) = mchose_mouse::parse_reply(frame) {
            assert_valid_reading(r, "mchose_mouse");
        }
        if let Some(r) = msi_gm41::parse_frame(frame, 0x7d04) {
            assert_valid_reading(r, "msi_gm41");
        }
        if let Some(r) = nintendo::parse_report(frame) {
            assert_valid_reading(r, "nintendo");
        }
        for bt in [false, true] {
            let _ = playstation::parse_dualsense(frame, bt);
            for adapter in [false, true] {
                let _ = playstation::parse_dualshock4(frame, bt, adapter);
            }
        }
        pulse_state = pulse3d::remember(pulse_state, Some(frame));
        if let Some(st) = pulse_state {
            if let Some(cap) = st.capacity {
                assert!(cap <= 100, "pulse3d emitted out-of-range capacity {cap}");
            }
        }
        if let Some(r) = rapoo::parse_status(frame) {
            assert_valid_reading(r, "rapoo");
        }
        let _ = razer::parse_reply(frame, 0x80);
        let _ = rog_omni::parse_mouse(frame);
        let _ = rog_omni::parse_keyboard(frame);
        for wired in [false, true] {
            for vid in [0x258Au16, 0x320F] {
                let _ = sinowealth::parse_reply(frame, wired, vid);
            }
        }
        if let Some(r) = turtle_beach::parse_battery(frame) {
            assert_valid_reading(r, "turtle_beach");
        }
        let _ = yjx::parse_status(frame);
        let _ = yjx::parse_reply(frame);
        let _ = zowie::millivolts_of(frame);
    }

    // Sanity check: registry contains all 37 built-in drivers.
    assert_eq!(DriverRegistry::new().driver_count(), 37);
}

#[test]
fn all_declarative_table_entries_and_helpers_survive_malformed_corpus_without_panic() {
    let corpus = build_malformed_corpus();
    let entries = table::devices();
    assert!(
        entries.len() >= 180,
        "expected full declarative table (>= 180 entries), got {}",
        entries.len()
    );

    let partial_empty = table::Partial::default();
    let mut partial_with_scratch = table::Partial::default();
    partial_with_scratch.merge(
        &table::Fields::default()
            .with_scratch("_nuphyMode", 2)
            .with_scratch("_mode", 1),
    );

    for entry in entries {
        let product_id = entry.product_ids.first().copied().unwrap_or(0);
        let all_steps = entry
            .steps
            .iter()
            .chain(entry.fallback_steps.iter().flatten());

        for step in all_steps {
            let _ = step.request.skips(&partial_empty);
            let _ = step.request.build(&partial_empty);
            let _ = step.request.build(&partial_with_scratch);

            for frame in &corpus {
                let _ = (step.parse)(frame, product_id, &partial_empty);
                let _ = (step.parse)(frame, product_id, &partial_with_scratch);
            }
        }
    }

    // Directly exercise public table helpers on the full malformed corpus as well.
    let epos_step = table::helpers::epos_battery;
    let asus_m = table::helpers::asus_mouse;
    let asus_q = table::helpers::asus_mouse_quarters;
    let nova_w = table::helpers::nova_wireless;
    let nova_7 = table::helpers::nova7;
    let ajazz = table::helpers::ajazz_mkbms;
    let aerox = table::helpers::aerox_battery;
    let nape = table::helpers::nape_linked;
    let mchose_st = table::helpers::mchose_status;
    let strix = table::helpers::strix_go;
    let nordic = table::helpers::nordic_battery;
    let slip = table::helpers::slipstream_v2(0x01);
    let aerox3 = table::helpers::aerox3_gen2(0x92);

    for frame in &corpus {
        let _ = epos_step(frame, 0x0001, &partial_empty);
        let _ = asus_m(frame, 0x0001, &partial_empty);
        let _ = asus_q(frame, 0x0001, &partial_empty);
        let _ = nova_w(frame, 0x0001, &partial_empty);
        let _ = nova_7(frame, 0x2202, &partial_empty);
        let _ = ajazz(frame, 0x0001, &partial_empty);
        let _ = aerox(frame, 0x0001, &partial_empty);
        let _ = nape(frame, 0x0001, &partial_empty);
        let _ = mchose_st(frame, 0x0001, &partial_empty);
        let _ = strix(frame, 0x0001, &partial_empty);
        let _ = nordic(frame, 0x0001, &partial_empty);
        let _ = slip(frame, 0x0001, &partial_empty);
        let _ = aerox3(frame, 0x0001, &partial_empty);
        let _ = table::helpers::asus_keyboard(frame, 4);
        let _ = table::helpers::hecate_battery(frame, 0x01);
        let _ = table::helpers::nuphy_refused(frame, 0x01, 0x0001);
        let _ = table::helpers::nuphy_battery(frame, 0x0000, 0x0001);
        let _ = table::helpers::epos_crc(frame);
    }
}

/// Scripted `HidPort` returning a single canned frame (used to test `tabled::run_steps` end-to-end
/// against out-of-range and empty frames without physical hardware).
struct CannedHidPort {
    frame: Vec<u8>,
}

impl tabled::HidPort for CannedHidPort {
    fn acquire(&mut self, _path: &CStr) -> Res<()> {
        Ok(())
    }

    fn read(&mut self, _path: &CStr, _timeout_ms: i32) -> Res<Vec<u8>> {
        Ok(self.frame.clone())
    }

    fn read_queued(&mut self, _path: &CStr) -> Res<Vec<Vec<u8>>> {
        Ok(Vec::new())
    }

    fn write(&mut self, _path: &CStr, bytes: &[u8]) -> Res<usize> {
        Ok(bytes.len())
    }

    fn get_feature_report(&mut self, _path: &CStr, _report_id: u8, _length: usize) -> Res<Vec<u8>> {
        Ok(self.frame.clone())
    }

    fn send_feature_report(&mut self, _path: &CStr, _bytes: &[u8]) -> Res<()> {
        Ok(())
    }
}

#[test]
fn tabled_engine_rejects_out_of_bounds_capacity_and_bad_checksum_replies() {
    // 1. Verify tabled::run_steps rejects any step emitting capacity > 100 as structured Err.
    let mut port = CannedHidPort {
        frame: vec![0xaa, 0xbb, 150],
    };
    let channel = Channel {
        path: CString::new("fake-tabled-ch").unwrap(),
        usage_page: 0xff00,
        usage: 0x0001,
        interface: 1,
    };
    let entry = table::Entry {
        steps: vec![table::Step::feature(0xaa, 8, |f, _, _| {
            f.get(2).copied().map(table::Part::level)
        })
        .with_wait(0)
        .with_tries(1)],
        ..table::Entry::new("Synthetic Out-of-Range Device", "mouse", 0x1234, &[0x5678])
    };
    let err = tabled::run_steps(&mut port, &channel, &entry, &entry.steps, 0x5678)
        .expect_err("capacity > 100 must return structured Err");
    assert!(err.contains("150"));

    // 2. Verify checksum-bearing parsers explicitly reject corrupted checksum frames.
    // Compx 0x13 (20-byte report): valid frame then corrupt checksum byte.
    let mut compx_frame = [0u8; 20];
    compx_frame[0] = 0x13;
    compx_frame[1] = 0x4a;
    compx_frame[2] = 0x01;
    compx_frame[3] = 0x00;
    compx_frame[4] = 0x02;
    compx_frame[5] = 85;
    compx_frame[19] = compx_frame[..19]
        .iter()
        .fold(0u8, |acc, &b| acc.wrapping_add(b));
    assert!(compx::parse_frame(&compx_frame).is_some());
    compx_frame[19] ^= 0x01; // corrupt checksum
    assert_eq!(compx::parse_frame(&compx_frame), None);

    // Compx 0x13 with valid checksum but out-of-range battery (>100) must be rejected.
    compx_frame[5] = 150;
    compx_frame[19] = compx_frame[..19]
        .iter()
        .fold(0u8, |acc, &b| acc.wrapping_add(b));
    assert_eq!(compx::parse_frame(&compx_frame), None);

    // Bytech 8K: valid packet then corrupt checksum byte.
    let mut b8k = vec![0x09, 0x66, 0x01, 0x01, 0x04, 0xfe, 0x05, 80, 0x00, 0x00];
    b8k[9] = b8k[1..9].iter().fold(0u8, |acc, &b| acc.wrapping_add(b));
    assert!(bytech_8k::valid(&b8k));
    assert!(bytech_8k::parse_frame(&b8k).is_some());
    b8k[9] ^= 0xff; // corrupt checksum
    assert!(!bytech_8k::valid(&b8k));
    assert_eq!(bytech_8k::parse_frame(&b8k), None);

    // Keychron 0x52: rejects out-of-range >100 percentage.
    assert_eq!(
        keychron::parse_feature_reply(&[0x52, 101, 0x01, 0x00, 0x00]),
        None
    );
    assert_eq!(
        keychron::parse_feature_reply(&[0x52, 255, 0x01, 0x00, 0x01]),
        None
    );

    // EPOS Capricorn CRC: valid CRC then flipped CRC byte rejected.
    let mut epos = [0u8; 64];
    epos[0] = 0x07;
    epos[1] = 0x01;
    epos[2] = 0x02;
    epos[3] = 0x03;
    epos[4] = 0x04;
    epos[5] = 0x02;
    epos[6] = 0x01;
    epos[7] = 0x01;
    epos[8] = 75;
    epos[9] = table::helpers::epos_crc(&epos[..9]);
    let mut bad_epos = epos;
    bad_epos[9] ^= 0x55;
    assert_eq!(
        table::helpers::epos_battery(&bad_epos, 0x0001, &table::Partial::default()),
        None
    );

    // BlackShark V3X XOR checksum: corrupted checksum byte rejected.
    let bs_step = table::helpers::black_shark_v3x(0x80, |v| Some(table::Part::level(v)));
    let mut bs = [0u8; 64];
    bs[0] = 0x00;
    bs[1] = 0x1f;
    bs[6] = 0x80;
    bs[7] = 90;
    bs[62] = 0xff; // intentionally invalid XOR checksum
    assert_eq!((bs_step.parse)(&bs, 0x0574, &table::Partial::default()), None);

    // Verify `test_device` + `table::find` does not panic for empty names/channels.
    let empty_dev = test_device(0x0000, 0x0000, "", &[]);
    assert!(table::find(&empty_dev).is_none());
}
