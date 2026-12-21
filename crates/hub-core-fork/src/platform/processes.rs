//! Running conflicting-vendor-app tracker (replaces Windows `tasklist` / Toolhelp snapshots).
//!
//! On macOS, the Swift host can inject currently running vendor software names (such as
//! `Logi Options+`, `Razer Synapse`, `iCUE`, `lghub_agent`) via [`set_running_processes`] so
//! drivers avoid active-write collisions on shared vendor HID collections.

use std::sync::{LazyLock, RwLock};

static RUNNING_PROCESSES: LazyLock<RwLock<Option<Vec<String>>>> = LazyLock::new(|| RwLock::new(None));

/// Updates the process-name list reported by [`image_names`].
///
/// Pass `None` to clear the injected list (equivalent to "unable to inspect running processes").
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn injected_process_list_detects_vendor_conflicts() {
        set_running_processes(Some(vec!["Razer Synapse 3".into(), "lghub_agent".into()]));
        assert!(any_conflicting_process(&["synapse", "g hub"]));
        assert!(!any_conflicting_process(&["icue"]));
        set_running_processes(None);
        assert!(image_names().is_none());
    }
}
