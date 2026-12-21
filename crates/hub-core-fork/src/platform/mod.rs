//! Cross-platform bounded HID report, read-only listen, process conflict, and serial helpers.
//!
//! Replaces `hub-core/src/win/*` without pulling in any `windows` crate dependencies:
//! - [`report`]: transient control-pipe Output / Input report transfers on a bounded worker thread.
//! - [`listen`]: read-only input listening for broadcast-only 2.4G receivers.
//! - [`processes`]: injectable conflicting-vendor-app list (e.g. G HUB, Razer Synapse, iCUE).
//! - [`serial`]: pure-Rust serial frame helpers and non-Windows stub for COM-port-only headsets.

pub mod listen;
pub mod processes;
pub mod report;
pub mod serial;
