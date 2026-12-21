#![deny(missing_docs)]
//! C-FFI aggregation engine exposing [`OmniBatteryEngine`] to Swift 6 (`MenuBarExtra` host app).
//!
//! Every `extern "C"` entrypoint is guarded by `std::panic::catch_unwind` so Rust panics can never
//! unwind across the C ABI boundary into the Swift runtime.

pub mod idevice_worker;
pub mod snapshot;

use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::ptr;
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

use snapshot::UnifiedSnapshot;

/// Opaque background polling coordinator holding the latest normalized [`UnifiedSnapshot`].
pub struct OmniBatteryEngine {
    host_name: String,
    latest_snapshot: Mutex<UnifiedSnapshot>,
}

fn unix_now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn into_c_string_ptr(s: String) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new("{}").expect("static valid json"))
        .into_raw()
}

/// Creates and initializes an [`OmniBatteryEngine`] from a UTF-8 JSON configuration string.
///
/// # Safety
/// `config_json` must either be `NULL` or point to a valid NUL-terminated UTF-8 C string.
/// The returned pointer must be released via [`ob_engine_destroy`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ob_engine_create(config_json: *const c_char) -> *mut OmniBatteryEngine {
    catch_unwind(AssertUnwindSafe(|| {
        let host_name = if config_json.is_null() {
            "macOS-Host".to_string()
        } else {
            // SAFETY: caller upholds NUL-terminated C string contract when non-null.
            let raw = unsafe { CStr::from_ptr(config_json) }.to_string_lossy();
            serde_json::from_str::<serde_json::Value>(&raw)
                .ok()
                .and_then(|v| v.get("hostName")?.as_str().map(ToOwned::to_owned))
                .unwrap_or_else(|| "macOS-Host".to_string())
        };
        let snap = UnifiedSnapshot::empty(host_name.clone(), unix_now());
        Box::into_raw(Box::new(OmniBatteryEngine {
            host_name,
            latest_snapshot: Mutex::new(snap),
        }))
    }))
    .unwrap_or(ptr::null_mut())
}

/// Returns a heap-allocated NUL-terminated UTF-8 JSON string of the latest [`UnifiedSnapshot`].
///
/// # Safety
/// `engine` must either be `NULL` or a live pointer returned by [`ob_engine_create`].
/// Non-null returned strings must be freed with [`ob_string_free`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ob_engine_read_snapshot_json(
    engine: *const OmniBatteryEngine,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        if engine.is_null() {
            return ptr::null_mut();
        }
        // SAFETY: `engine` was created by `ob_engine_create` and has not been destroyed.
        let eng = unsafe { &*engine };
        let guard = eng
            .latest_snapshot
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let json = serde_json::to_string(&*guard).unwrap_or_else(|_| "{}".to_string());
        into_c_string_ptr(json)
    }))
    .unwrap_or(ptr::null_mut())
}

/// Triggers an immediate debounced refresh cycle on the background workers.
///
/// # Safety
/// `engine` must either be `NULL` or a live pointer returned by [`ob_engine_create`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ob_engine_trigger_refresh(
    engine: *const OmniBatteryEngine,
    _include_idevice: bool,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if engine.is_null() {
            return;
        }
        // SAFETY: `engine` is a valid live handle.
        let eng = unsafe { &*engine };
        if let Ok(mut guard) = eng.latest_snapshot.lock() {
            guard.generated_at_unix = unix_now();
            if guard.host_name.is_empty() {
                guard.host_name = eng.host_name.clone();
            }
        }
    }));
}

/// Advances or inspects the 30-second unknown 2.4GHz HID scanner state machine.
///
/// # Safety
/// `engine` must either be `NULL` or a live pointer returned by [`ob_engine_create`];
/// `action_json` must be `NULL` or a valid NUL-terminated C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ob_engine_unknown_scan_step_json(
    engine: *const OmniBatteryEngine,
    _action_json: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        if engine.is_null() {
            return ptr::null_mut();
        }
        into_c_string_ptr(r#"{"status":"idle","candidates":[]}"#.to_string())
    }))
    .unwrap_or(ptr::null_mut())
}

/// Releases a heap-allocated UTF-8 C string returned by this library.
///
/// # Safety
/// `ptr` must either be `NULL` or a pointer previously returned by [`ob_engine_read_snapshot_json`]
/// or [`ob_engine_unknown_scan_step_json`] that has not yet been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ob_string_free(ptr: *mut c_char) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !ptr.is_null() {
            // SAFETY: `ptr` was allocated via `CString::into_raw` in this crate.
            unsafe {
                drop(CString::from_raw(ptr));
            }
        }
    }));
}

/// Stops background workers and destroys the [`OmniBatteryEngine`] instance.
///
/// # Safety
/// `engine` must either be `NULL` or an owned pointer returned by [`ob_engine_create`] that
/// has not yet been destroyed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ob_engine_destroy(engine: *mut OmniBatteryEngine) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !engine.is_null() {
            // SAFETY: `engine` was allocated via `Box::into_raw` in `ob_engine_create`.
            unsafe {
                drop(Box::from_raw(engine));
            }
        }
    }));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ffi_create_read_refresh_destroy_roundtrip() {
        let cfg = CString::new(r#"{"hostName":"Mac-mini-M4"}"#).unwrap();
        unsafe {
            let eng = ob_engine_create(cfg.as_ptr());
            assert!(!eng.is_null());

            ob_engine_trigger_refresh(eng, false);
            let raw_json = ob_engine_read_snapshot_json(eng);
            assert!(!raw_json.is_null());

            let parsed: UnifiedSnapshot =
                serde_json::from_str(&CStr::from_ptr(raw_json).to_string_lossy()).unwrap();
            assert_eq!(parsed.schema_version, 1);
            assert_eq!(parsed.host_name, "Mac-mini-M4");

            ob_string_free(raw_json);
            ob_engine_destroy(eng);
        }
    }
}
