//! Running conflicting-vendor-app tracker (replaces Windows `tasklist` / Toolhelp snapshots).
//!
//! On macOS, the Swift host or test harnesses can inject currently running vendor software names
//! (such as `Logi Options+`, `Razer Synapse`, `iCUE`, `SteelSeries GG`, `lghub_agent`) via
//! [`set_running_processes`]. When no injected list is active, [`detect_vendor_conflict`] performs
//! a strictly read-only, non-privileged process-name lookup (never terminating or signaling any
//! external process, requiring zero TCC permissions, and introducing zero network dependencies).

use std::sync::{LazyLock, Mutex, RwLock};
use std::time::{Duration, Instant};

static RUNNING_PROCESSES: LazyLock<RwLock<Option<Vec<String>>>> = LazyLock::new(|| RwLock::new(None));

/// Cache duration for read-only OS process table snapshots when no process list is injected.
const OS_PROCESS_CACHE_TTL: Duration = Duration::from_secs(5);

struct OsProcessCache {
    fetched_at: Instant,
    names: Vec<String>,
}

static OS_PROCESS_CACHE: LazyLock<Mutex<Option<OsProcessCache>>> = LazyLock::new(|| Mutex::new(None));

/// Read-only signature mapping a hardware vendor/driver to official companion software process
/// names known to contend for exclusive Vendor-Defined HID interfaces.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct VendorConflictRule {
    /// USB Vendor IDs associated with this official companion suite.
    pub vendor_ids: &'static [u16],
    /// Built-in `hub-core-fork` driver IDs associated with this official companion suite.
    pub driver_ids: &'static [&'static str],
    /// Human-readable name of the official vendor suite.
    pub suite_name: &'static str,
    /// Case-insensitive process image substrings identifying conflicting daemons or apps.
    pub process_needles: &'static [&'static str],
}

/// Known official peripheral companion suites whose background daemons commonly hold vendor HID
/// collections and cause 2.4GHz battery poll timeouts or write refusals.
pub const VENDOR_CONFLICT_RULES: &[VendorConflictRule] = &[
    VendorConflictRule {
        vendor_ids: &[0x046D],
        driver_ids: &["hidpp", "logitech-f2"],
        suite_name: "Logitech G HUB / Logi Options+",
        process_needles: &[
            "lghub",
            "logitech g hub",
            "g hub",
            "logioptionsplus",
            "logi options",
            "logimgrdaemon",
        ],
    },
    VendorConflictRule {
        vendor_ids: &[0x1532],
        driver_ids: &["razer", "barracuda-x", "kraken-serial"],
        suite_name: "Razer Synapse",
        process_needles: &[
            "razer synapse",
            "razersynapse",
            "synapse",
            "razerappengine",
            "razer central",
            "razercentral",
        ],
    },
    VendorConflictRule {
        vendor_ids: &[0x1B1C],
        driver_ids: &["corsair-nxp"],
        suite_name: "Corsair iCUE",
        process_needles: &[
            "icue",
            "corsair icue",
            "corsairservice",
            "icuedevicepluginhost",
        ],
    },
    VendorConflictRule {
        vendor_ids: &[0x1038],
        driver_ids: &[],
        suite_name: "SteelSeries GG",
        process_needles: &[
            "steelseries gg",
            "steelseriesgg",
            "steelseriesengine",
            "steelseriessonar",
            "steelseries",
        ],
    },
    VendorConflictRule {
        vendor_ids: &[0x0B05],
        driver_ids: &["rog-omni"],
        suite_name: "ASUS Armoury Crate",
        process_needles: &[
            "armoury crate",
            "armourycrate",
            "rog live service",
            "asusframework",
        ],
    },
    VendorConflictRule {
        vendor_ids: &[0x0951, 0x03F0],
        driver_ids: &[],
        suite_name: "HyperX NGENUITY",
        process_needles: &["ngenuity", "hyperx"],
    },
    VendorConflictRule {
        vendor_ids: &[0x054C],
        driver_ids: &["inzone", "pulse3d"],
        suite_name: "Sony INZONE Hub",
        process_needles: &["inzone hub", "inzonehub"],
    },
    VendorConflictRule {
        vendor_ids: &[0x3329],
        driver_ids: &["audeze"],
        suite_name: "Audeze HQ",
        process_needles: &["audeze hq", "audezehq"],
    },
    VendorConflictRule {
        vendor_ids: &[0x10F5, 0x1E7D],
        driver_ids: &["turtle-beach"],
        suite_name: "Turtle Beach Swarm",
        process_needles: &["turtle beach", "swarm ii", "roccat swarm"],
    },
    VendorConflictRule {
        vendor_ids: &[0x046A],
        driver_ids: &["cherry"],
        suite_name: "CHERRY UTILITY",
        process_needles: &["cherry utility", "cherryutility"],
    },
    VendorConflictRule {
        vendor_ids: &[0x1395],
        driver_ids: &[],
        suite_name: "EPOS Gaming Suite",
        process_needles: &["epos gaming suite"],
    },
    VendorConflictRule {
        vendor_ids: &[0x0B0E],
        driver_ids: &[],
        suite_name: "Jabra Direct",
        process_needles: &["jabra direct"],
    },
    VendorConflictRule {
        vendor_ids: &[0x1462],
        driver_ids: &["msi-gm41"],
        suite_name: "MSI Center",
        process_needles: &["msi center", "dragon center"],
    },
    VendorConflictRule {
        vendor_ids: &[0x258A, 0x320F],
        driver_ids: &["sinowealth"],
        suite_name: "Glorious Core",
        process_needles: &["glorious core", "gloriouscore"],
    },
];

/// Updates the process-name list reported by [`image_names`].
///
/// Pass `None` to clear the injected list (falling back to read-only OS inspection in
/// [`detect_vendor_conflict`] and returning `None` from [`image_names`]).
pub fn set_running_processes(names: Option<Vec<String>>) {
    let mut guard = RUNNING_PROCESSES
        .write()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    *guard = names;
}

/// Returns the currently injected running process image names, or `None` when none are set.
pub fn image_names() -> Option<Vec<String>> {
    RUNNING_PROCESSES
        .read()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .clone()
}

/// Returns `true` when any injected process name matches one of `needles` (case-insensitive substring).
pub fn any_conflicting_process(needles: &[&str]) -> bool {
    let Some(names) = image_names() else {
        return false;
    };
    names.iter().any(|name| {
        let lower = name.to_ascii_lowercase();
        needles
            .iter()
            .any(|needle| lower.contains(&needle.to_ascii_lowercase()))
    })
}

/// Returns the basename of a process command path (stripping leading `/` or `\` directories) and
/// trimming surrounding whitespace.
fn normalize_process_label(raw: &str) -> &str {
    let trimmed = raw.trim();
    trimmed
        .rsplit(['/', '\\'])
        .next()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(trimmed)
}

fn rule_matches_device(rule: &VendorConflictRule, vendor_id: u16, driver_id: Option<&str>) -> bool {
    rule.vendor_ids.contains(&vendor_id)
        || driver_id.is_some_and(|id| rule.driver_ids.contains(&id))
}

/// Pure, deterministic read-only vendor conflict matcher evaluated against an explicit slice of
/// running process names.
///
/// Returns the first normalized conflicting process image name matching `(vendor_id, driver_id)`,
/// or `None` when no known vendor suite daemon is present in `running_processes`.
pub fn detect_vendor_conflict_in<S: AsRef<str>>(
    vendor_id: u16,
    driver_id: Option<&str>,
    running_processes: &[S],
) -> Option<String> {
    let matching_rules: Vec<&VendorConflictRule> = VENDOR_CONFLICT_RULES
        .iter()
        .filter(|rule| rule_matches_device(rule, vendor_id, driver_id))
        .collect();
    if matching_rules.is_empty() {
        return None;
    }

    for raw in running_processes {
        let raw_str = raw.as_ref().trim();
        if raw_str.is_empty() {
            continue;
        }
        let label = normalize_process_label(raw_str);
        let full_lower = raw_str.to_ascii_lowercase();
        let label_lower = label.to_ascii_lowercase();
        for rule in &matching_rules {
            if rule
                .process_needles
                .iter()
                .any(|needle| label_lower.contains(needle) || full_lower.contains(needle))
            {
                return Some(label.to_string());
            }
        }
    }
    None
}

/// Strictly read-only, non-privileged OS process list lookup cached for [`OS_PROCESS_CACHE_TTL`].
///
/// Never signals or terminates any process and silently returns an empty list if execution is
/// unavailable (for example, inside a restricted test sandbox).
#[cfg(unix)]
fn read_only_os_process_names() -> Vec<String> {
    let mut cache = OS_PROCESS_CACHE
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    if let Some(entry) = cache.as_ref() {
        if entry.fetched_at.elapsed() < OS_PROCESS_CACHE_TTL {
            return entry.names.clone();
        }
    }

    let names = std::process::Command::new("/bin/ps")
        .args(["-axo", "comm="])
        .output()
        .ok()
        .filter(|out| out.status.success())
        .map(|out| {
            String::from_utf8_lossy(&out.stdout)
                .lines()
                .map(|line| line.trim().to_string())
                .filter(|line| !line.is_empty())
                .collect::<Vec<String>>()
        })
        .unwrap_or_default();

    *cache = Some(OsProcessCache {
        fetched_at: Instant::now(),
        names: names.clone(),
    });
    names
}

#[cfg(not(unix))]
fn read_only_os_process_names() -> Vec<String> {
    Vec::new()
}

/// Detects a potentially conflicting official vendor driver process for `(vendor_id, driver_id)`.
///
/// Uses the injected process list from [`set_running_processes`] when present; otherwise performs
/// a cached, strictly read-only OS process-name check only when `(vendor_id, driver_id)` matches
/// a rule in [`VENDOR_CONFLICT_RULES`].
pub fn detect_vendor_conflict(vendor_id: u16, driver_id: Option<&str>) -> Option<String> {
    let has_rule = VENDOR_CONFLICT_RULES
        .iter()
        .any(|rule| rule_matches_device(rule, vendor_id, driver_id));
    if !has_rule {
        return None;
    }

    if let Some(injected) = image_names() {
        return detect_vendor_conflict_in(vendor_id, driver_id, &injected);
    }

    let os_names = read_only_os_process_names();
    detect_vendor_conflict_in(vendor_id, driver_id, &os_names)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn injected_process_list_detects_vendor_conflicts() {
        set_running_processes(Some(vec!["Razer Synapse 3".into(), "lghub_agent".into()]));
        assert!(any_conflicting_process(&["synapse", "g hub"]));
        assert!(!any_conflicting_process(&["icue"]));
        assert_eq!(
            detect_vendor_conflict(0x046D, Some("hidpp")).as_deref(),
            Some("lghub_agent")
        );
        assert_eq!(
            detect_vendor_conflict(0x1532, Some("razer")).as_deref(),
            Some("Razer Synapse 3")
        );
        assert_eq!(detect_vendor_conflict(0x1B1C, Some("corsair-nxp")), None);
        set_running_processes(Some(Vec::new()));
        assert_eq!(detect_vendor_conflict(0x046D, Some("hidpp")), None);
        set_running_processes(None);
        assert!(image_names().is_none());
    }

    #[test]
    fn vendor_conflict_matcher_covers_major_vendor_suites_and_strips_paths() {
        let procs = vec![
            "/Applications/lghub.app/Contents/MacOS/lghub_agent".to_string(),
            "Razer Synapse 3".to_string(),
            "/Applications/Corsair iCUE/iCUE.app/Contents/MacOS/iCUE".to_string(),
            "SteelSeries GG".to_string(),
        ];

        assert_eq!(
            detect_vendor_conflict_in(0x046D, Some("hidpp"), &procs).as_deref(),
            Some("lghub_agent")
        );
        assert_eq!(
            detect_vendor_conflict_in(0x1532, Some("razer"), &procs).as_deref(),
            Some("Razer Synapse 3")
        );
        assert_eq!(
            detect_vendor_conflict_in(0x1B1C, Some("corsair-nxp"), &procs).as_deref(),
            Some("iCUE")
        );
        assert_eq!(
            detect_vendor_conflict_in(0x1038, Some("tabled"), &procs).as_deref(),
            Some("SteelSeries GG")
        );
        // Unrelated vendor without a matching suite must not report a false conflict.
        assert_eq!(detect_vendor_conflict_in(0x3554, Some("kysona"), &procs), None);
        // Empty process list reports no conflict.
        let empty: Vec<String> = Vec::new();
        assert_eq!(detect_vendor_conflict_in(0x046D, Some("hidpp"), &empty), None);
    }
}
