//! Pairs a device's wired USB charging PID with its 2.4GHz wireless receiver PID so charging
//! state merges into a single unified card instead of duplicating device entries.

/// Static mapping between a 2.4GHz dongle Product ID and its companion wired USB charging Product ID.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CablePair {
    /// USB Vendor ID shared by the dongle and wired mode.
    pub vendor_id: u16,
    /// USB Product ID of the 2.4GHz wireless receiver.
    pub dongle_pid: u16,
    /// USB Product ID exposed when the peripheral is plugged in via USB-C cable.
    pub wired_pid: u16,
}

/// Registry of known wired-to-2.4G PID pairs.
pub const KNOWN_CABLE_PAIRS: &[CablePair] = &[CablePair {
    vendor_id: 0x3554,
    dongle_pid: 0xF503,
    wired_pid: 0xF501,
}];

/// Resolves the companion 2.4GHz `dongle_pid` for a connected `wired_pid`, if known.
pub fn matching_dongle_pid(vendor_id: u16, wired_pid: u16) -> Option<u16> {
    KNOWN_CABLE_PAIRS
        .iter()
        .find(|p| p.vendor_id == vendor_id && p.wired_pid == wired_pid)
        .map(|p| p.dongle_pid)
}
