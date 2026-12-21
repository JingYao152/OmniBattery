/**
 * @file omnibattery_core.h
 * @brief C-ABI boundary between the Rust hardware polling core (`omnibattery-core`)
 *        and the Swift 6 macOS application (`OmniBattery.app`).
 *
 * @note Thread-Safety & Ownership Contract:
 *   1. All `HidDevice` handles remain strictly confined to an internal single-threaded
 *      Rust poller owned by `OmniBatteryEngine` and are never exposed across FFI.
 *   2. Every `extern "C"` function catches Rust panics via `std::panic::catch_unwind`
 *      so unwinding never crosses into the Swift runtime.
 *   3. Every `char*` returned by `ob_engine_read_snapshot_json` or
 *      `ob_engine_unknown_scan_step_json` is heap-allocated by Rust and MUST be
 *      released exactly once via `ob_string_free`.
 */

#ifndef OMNIBATTERY_CORE_H
#define OMNIBATTERY_CORE_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * @brief Opaque handle representing a running `OmniBatteryEngine` instance.
 */
typedef struct OmniBatteryEngine OmniBatteryEngine;

/**
 * @brief Creates and initializes a new `OmniBatteryEngine` instance.
 *
 * @param config_json Optional NUL-terminated UTF-8 JSON configuration string
 *                    (e.g. `{"hostName":"Mac-mini-M4"}`), or `NULL` for defaults.
 * @return Owned pointer to `OmniBatteryEngine`, or `NULL` if initialization fails.
 *         Caller MUST eventually destroy the returned handle with `ob_engine_destroy`.
 */
OmniBatteryEngine* ob_engine_create(const char* config_json);

/**
 * @brief Reads the latest normalized battery snapshot serialized as UTF-8 JSON (`UnifiedSnapshot`).
 *
 * @param engine Non-null pointer to a live `OmniBatteryEngine` instance.
 * @return Heap-allocated NUL-terminated UTF-8 JSON string, or `NULL` if `engine` is `NULL`.
 *         Caller MUST release the returned buffer with `ob_string_free`.
 */
char* ob_engine_read_snapshot_json(const OmniBatteryEngine* engine);

/**
 * @brief Requests an immediate debounced refresh cycle on the background polling workers.
 *
 * @param engine          Pointer to a live `OmniBatteryEngine` instance (no-op if `NULL`).
 * @param include_idevice When `true`, also schedules an immediate `usbmuxd` iOS/watchOS poll.
 */
void ob_engine_trigger_refresh(const OmniBatteryEngine* engine, bool include_idevice);

/**
 * @brief Advances or queries the 30-second unknown 2.4GHz HID power-cycle scanner state machine.
 *
 * @param engine      Non-null pointer to a live `OmniBatteryEngine` instance.
 * @param action_json Optional NUL-terminated UTF-8 JSON command payload.
 * @return Heap-allocated NUL-terminated UTF-8 JSON status object, or `NULL` on error.
 *         Caller MUST release the returned buffer with `ob_string_free`.
 */
char* ob_engine_unknown_scan_step_json(const OmniBatteryEngine* engine, const char* action_json);

/**
 * @brief Releases a UTF-8 C string previously allocated and returned by `omnibattery-core`.
 *
 * @param ptr Pointer returned by `ob_engine_read_snapshot_json` or
 *            `ob_engine_unknown_scan_step_json` (safe no-op if `NULL`).
 */
void ob_string_free(char* ptr);

/**
 * @brief Gracefully stops background workers and deallocates the `OmniBatteryEngine` instance.
 *
 * @param engine Owned engine pointer returned by `ob_engine_create` (safe no-op if `NULL`).
 *               Must not be accessed after this call returns.
 */
void ob_engine_destroy(OmniBatteryEngine* engine);

#ifdef __cplusplus
}
#endif

#endif /* OMNIBATTERY_CORE_H */
