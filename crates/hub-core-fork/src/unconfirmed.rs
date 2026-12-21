//! Registry of upstream-ported USB VID:PIDs whose protocol rules were reverse-engineered from
//! vendor software or Linux drivers and have not yet been owner-confirmed on physical hardware.

/// Lowercase `"vvvv:pppp"` USB hardware identifiers awaiting owner confirmation.
pub const IDS: &[&str] = &[
    "093a:eb01",
    "03f0:018b",
    "04a5:800a",
    "04a5:800d",
    "056d:c077",
    "05ac:024f",
    "03f0:0ac1",
    "046d:0b39",
    "0b05:18e5",
    "0b05:18e3",
    "0b05:1949",
    "0b05:1ad3",
    "0b05:1afa",
    "0b05:1b84",
    "0b05:1d41",
    "0c45:8032",
    "0c45:fdfd",
    "0c45:fef9",
    "0c45:fefc",
    "0ecb:20a5",
    "1038:12e0",
    "1038:12e5",
    "1038:225d",
    "10f5:5002",
    "10f5:5004",
    "1532:052c",
    "1532:0536",
    "1532:0550",
    "1532:0552",
    "19f5:1030",
    "19f5:1031",
    "19f5:1032",
    "19f5:1033",
    "19f5:1034",
    "19f5:1035",
    "19f5:1036",
    "19f5:1037",
    "19f5:1038",
    "19f5:103a",
    "19f5:103b",
    "19f5:103c",
    "19f5:2620",
    "19f5:8f01",
    "1b1c:1b50",
    "24ae:14a1",
    "24ae:46a1",
    "24ae:186a",
    "24ae:1905",
    "24ae:1906",
    "258a:2033",
    "258a:2034",
    "258a:2035",
    "258a:2036",
    "258a:2039",
    "258a:2019",
    "258a:201a",
    "258a:201b",
    "258a:201c",
    "258a:201d",
    "260d:1174",
    "260d:1175",
    "25a7:2420",
    "25a7:fa4a",
    "25a7:fa07",
    "25a7:fa08",
    "33e4:3908",
    "3554:fc0a",
    "3537:100f",
    "260d:0042",
    "39a5:3ff1",
    "37d7:6001",
    "3206:7015",
    "35bb:a22b",
    "35bb:a226",
    "35bb:a22a",
    "35bb:a225",
    "3738:00ee",
    "0db0:0d4c",
    "0db0:0d4b",
    "12d1:10db",
    "258a:0150",
    "3299:2736",
    "372e:106c",
    "373b:11ff",
    "3537:103e",
    "3537:1098",
    "35bb:d3fb",
    "35bb:a00b",
    "35bb:a211",
    "35bb:a228",
    "35bb:a229",
    "35bb:a23e",
    "35bb:a23f",
    "373b:108b",
    "373b:108c",
    "373b:1156",
    "373b:1179",
    "373b:11b5",
    "379a:0921",
    "379a:a006",
    "3837:3033",
    "3837:4245",
    "3837:418c",
    "3837:6013",
    "3837:600d",
    "391d:2a03",
    "391d:2a04",
    "391d:2a0a",
    "7768:6425",
    "7768:6426",
    "7768:642e",
    "7768:6d25",
    "7768:6d26",
    "7768:6d2e",
    "9886:0062",
];

/// Extracts lowercase `"vvvv:pppp"` from a decimal `"vendor:product:serial"` or `"audio:vvvv:pppp"` ID.
pub fn hardware_of(device_id: &str) -> Option<String> {
    if let Some(hw) = device_id.strip_prefix("audio:") {
        let hex = |s: &str| {
            s.len() == 4
                && s.bytes()
                    .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
        };
        return hw
            .split_once(':')
            .filter(|(v, p)| hex(v) && hex(p))
            .map(|_| hw.to_string());
    }
    let mut parts = device_id.splitn(3, ':');
    let vendor = parts.next()?;
    let product = parts.next()?;
    let digits = |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit());
    if !digits(vendor) || !digits(product) {
        return None;
    }
    let vendor: u64 = vendor.parse().ok()?;
    let product: u64 = product.parse().ok()?;
    Some(format!("{vendor:04x}:{product:04x}"))
}

/// Returns `true` if `device_id` maps to an entry in [`IDS`].
pub fn is_unconfirmed(device_id: &str) -> bool {
    hardware_of(device_id).is_some_and(|hw| IDS.contains(&hw.as_str()))
}
