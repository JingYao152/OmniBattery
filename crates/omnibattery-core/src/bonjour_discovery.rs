//! Local macOS Bonjour (`_apple-mobdev2._tcp`) discovery watcher and pure endpoint normalization.
//!
//! # Why Direct Bonjour Discovery Complements `/var/run/usbmuxd`
//! macOS `usbmuxd` discovers LAN Wi-Fi Sync iOS/iPadOS devices via `_apple-mobdev2._tcp`, then
//! runs an internal `com.apple.mobile.heartbeat` preflight before exposing a device through
//! `ListDevices` or `Listen`. On locked iPads (for example iPadOS 26 when screen-off),
//! `lockdownd` rejects `StartService("com.apple.mobile.heartbeat")` with
//! `0xe800001a (kAMDPasswordProtectedError)`, causing `usbmuxd` to silently discard the device
//! even though the iPad still accepts `StartSession` TLS and answers
//! `GetValue(Domain: "com.apple.mobile.battery")` over TCP port `62078`.
//!
//! This module observes `_apple-mobdev2._tcp` directly through macOS's built-in `libSystem`
//! `dns_sd` C API (zero third-party dynamic libraries, zero outbound network symbols, zero
//! subprocesses), resolves IPv4/IPv6 LAN addresses and BSD interface indices, and immediately
//! wakes `idevice-worker` whenever a paired device briefly wakes on Wi-Fi.

use std::net::{IpAddr, Ipv6Addr};

/// Resolved LAN Bonjour (`_apple-mobdev2._tcp`) endpoint for an Apple mobile device.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BonjourMobileEndpoint {
    /// Raw Bonjour service instance name (e.g. `"b6:48:27:ca:73:f8@fe80::...-supportsRP-26"`).
    pub service_name: String,
    /// Optional normalized lowercase Wi-Fi MAC extracted from the `<mac>@...` instance prefix.
    pub wifi_mac: Option<String>,
    /// BSD interface index reported by `mDNSResponder` (used as `sin6_scope_id` for IPv6
    /// link-local addresses).
    pub interface_index: u32,
    /// Usable LAN IP candidates ordered by preference: IPv4 first, then IPv6 global/ULA, then
    /// IPv6 link-local (`fe80::/10`).
    pub addresses: Vec<IpAddr>,
}

/// Returns `true` when `addr` is an IPv6 unicast link-local address (`fe80::/10`).
pub fn is_ipv6_link_local_addr(addr: Ipv6Addr) -> bool {
    (addr.segments()[0] & 0xffc0) == 0xfe80
}

/// Extracts and normalizes a lowercase colon-separated Wi-Fi MAC address (`xx:xx:xx:xx:xx:xx`)
/// from an Apple `_apple-mobdev2._tcp` service name or `EscapedFullServiceName`
/// (for example `"B6:48:27:CA:73:F8@fe80::...-supportsRP-26._apple-mobdev2._tcp.local."`).
///
/// Returns `None` when the prefix before `@` is missing or not a valid 6-octet hex MAC address.
pub fn extract_wifi_mac_from_service_name(service_name: &str) -> Option<String> {
    let prefix = service_name.trim().split('@').next()?.trim();
    let octets: Vec<&str> = prefix.split(':').collect();
    if octets.len() != 6 {
        return None;
    }
    if octets
        .iter()
        .all(|part| part.len() == 2 && part.bytes().all(|b| b.is_ascii_hexdigit()))
    {
        Some(prefix.to_ascii_lowercase())
    } else {
        None
    }
}

/// Deduplicates, filters out loopback/unspecified addresses, and orders LAN IP candidates
/// deterministically (IPv4 first, then IPv6 global/ULA, then IPv6 link-local).
pub fn order_and_dedup_ip_candidates(ips: Vec<IpAddr>) -> Vec<IpAddr> {
    let mut filtered: Vec<IpAddr> = ips
        .into_iter()
        .filter(|ip| !ip.is_loopback() && !ip.is_unspecified())
        .collect();
    filtered.sort_by_key(|ip| match ip {
        IpAddr::V4(v4) => (0u8, v4.octets().to_vec()),
        IpAddr::V6(v6) if !is_ipv6_link_local_addr(*v6) => (1u8, v6.octets().to_vec()),
        IpAddr::V6(v6) => (2u8, v6.octets().to_vec()),
    });
    filtered.dedup();
    filtered
}

/// Background handle owning the local `_apple-mobdev2._tcp` Bonjour discovery watcher.
///
/// Calling [`BonjourWatcherHandle::shutdown`] (or dropping the handle) immediately wakes the
/// blocking `poll(2)` loop via a self-pipe, deallocates all `DNSServiceRef` handles, and joins the
/// background thread cleanly.
#[cfg(all(target_os = "macos", feature = "idevice-backend"))]
pub struct BonjourWatcherHandle {
    endpoints: std::sync::Arc<std::sync::Mutex<std::collections::BTreeMap<(String, u32), BonjourMobileEndpoint>>>,
    shutdown_flag: std::sync::Arc<std::sync::atomic::AtomicBool>,
    wake_write_fd: std::os::raw::c_int,
    join_handle: Option<std::thread::JoinHandle<()>>,
}

#[cfg(all(target_os = "macos", feature = "idevice-backend"))]
impl BonjourWatcherHandle {
    /// Spawns the macOS native `libSystem` `DNSServiceBrowse` watcher for `_apple-mobdev2._tcp`.
    ///
    /// Whenever an Apple mobile device advertises `_apple-mobdev2._tcp` on the LAN (including
    /// locked iPads whose `usbmuxd` `heartbeat` preflight fails with `PasswordProtected`), the
    /// watcher resolves its IPv4/IPv6 addresses and triggers `wake_notify` with per-service
    /// debouncing so `idevice-worker` polls the device within its brief Wi-Fi wakeup window.
    pub fn spawn(wake_notify: std::sync::Arc<tokio::sync::Notify>) -> Option<Self> {
        let mut fds = [-1 as std::os::raw::c_int; 2];
        // SAFETY: `fds` is a valid 2-element C `int` array for POSIX `pipe(2)`.
        if unsafe { macos_dnssd::pipe(fds.as_mut_ptr()) } != 0 {
            return None;
        }
        let wake_read_fd = fds[0];
        let wake_write_fd = fds[1];

        let endpoints = std::sync::Arc::new(std::sync::Mutex::new(std::collections::BTreeMap::new()));
        let shutdown_flag = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
        let endpoints_for_thread = std::sync::Arc::clone(&endpoints);
        let shutdown_for_thread = std::sync::Arc::clone(&shutdown_flag);

        let Ok(join_handle) = std::thread::Builder::new()
            .name("idevice-bonjour".to_string())
            .spawn(move || {
                let wake_read_guard = macos_dnssd::OwnedFd::new(wake_read_fd);
                macos_dnssd::run_bonjour_watch_loop(
                    endpoints_for_thread,
                    wake_notify,
                    shutdown_for_thread,
                    wake_read_guard.as_raw_fd(),
                );
            })
        else {
            // SAFETY: Thread spawn failed, so both pipe ends are closed locally.
            unsafe {
                macos_dnssd::close(wake_read_fd);
                macos_dnssd::close(wake_write_fd);
            }
            return None;
        };

        Some(Self {
            endpoints,
            shutdown_flag,
            wake_write_fd,
            join_handle: Some(join_handle),
        })
    }

    /// Returns a point-in-time snapshot of all currently active resolved `_apple-mobdev2._tcp`
    /// Bonjour endpoints on the local network.
    pub fn snapshot_endpoints(&self) -> Vec<BonjourMobileEndpoint> {
        self.endpoints
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .values()
            .cloned()
            .collect()
    }

    /// Signals immediate shutdown to the Bonjour watcher thread and joins it cleanly.
    pub fn shutdown(&mut self) {
        self.shutdown_flag
            .store(true, std::sync::atomic::Ordering::SeqCst);
        // Closing the write end of the self-pipe wakes `poll(2)` immediately with `POLLHUP`
        // without issuing `write(2)` (eliminating any `SIGPIPE` risk in a Swift host process).
        if self.wake_write_fd >= 0 {
            let fd = self.wake_write_fd;
            self.wake_write_fd = -1;
            // SAFETY: `fd` is exclusively owned by this handle and closed at most once.
            unsafe {
                macos_dnssd::close(fd);
            }
        }
        if let Some(handle) = self.join_handle.take() {
            let _ = handle.join();
        }
    }
}

#[cfg(all(target_os = "macos", feature = "idevice-backend"))]
impl Drop for BonjourWatcherHandle {
    fn drop(&mut self) {
        self.shutdown();
    }
}

/// No-op Bonjour watcher stub used on non-macOS targets or when `idevice-backend` is disabled.
#[cfg(not(all(target_os = "macos", feature = "idevice-backend")))]
pub struct BonjourWatcherHandle;

#[cfg(not(all(target_os = "macos", feature = "idevice-backend")))]
impl BonjourWatcherHandle {
    /// Returns `None` on non-macOS targets or when `idevice-backend` is disabled.
    #[cfg(feature = "idevice-backend")]
    pub fn spawn(_wake_notify: std::sync::Arc<tokio::sync::Notify>) -> Option<Self> {
        None
    }

    /// Returns an empty endpoint list when native macOS Bonjour browsing is unavailable.
    pub fn snapshot_endpoints(&self) -> Vec<BonjourMobileEndpoint> {
        Vec::new()
    }

    /// No-op shutdown stub.
    pub fn shutdown(&mut self) {}
}

#[cfg(all(target_os = "macos", feature = "idevice-backend"))]
mod macos_dnssd {
    use std::collections::BTreeMap;
    use std::ffi::{CStr, CString, c_char, c_int, c_short, c_void};
    use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};
    use std::ptr;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::{Arc, Mutex};
    use std::time::{Duration, Instant};

    use super::{
        BonjourMobileEndpoint, extract_wifi_mac_from_service_name, order_and_dedup_ip_candidates,
    };

    type DNSServiceRef = *mut c_void;
    type DNSServiceFlags = u32;
    type DNSServiceErrorType = i32;
    type DNSServiceProtocol = u32;

    const K_DNS_SERVICE_ERR_NO_ERROR: DNSServiceErrorType = 0;
    const K_DNS_SERVICE_FLAGS_MORE_COMING: DNSServiceFlags = 0x1;
    const K_DNS_SERVICE_FLAGS_ADD: DNSServiceFlags = 0x2;
    const K_DNS_SERVICE_PROTOCOL_IPV4: DNSServiceProtocol = 0x01;
    const K_DNS_SERVICE_PROTOCOL_IPV6: DNSServiceProtocol = 0x02;

    const POLLIN: c_short = 0x0001;
    const POLLERR: c_short = 0x0008;
    const POLLHUP: c_short = 0x0010;
    const POLLNVAL: c_short = 0x0020;

    const AF_INET: u8 = 2;
    const AF_INET6: u8 = 30;

    const MOBDEV2_REGTYPE: &str = "_apple-mobdev2._tcp";
    const LOCAL_DOMAIN: &str = "local.";
    const PER_SERVICE_WAKE_DEBOUNCE: Duration = Duration::from_secs(5);
    const RESOLVE_TIMEOUT: Duration = Duration::from_millis(1_200);
    const ADDRINFO_TIMEOUT: Duration = Duration::from_millis(1_200);
    const ADDRINFO_DUAL_STACK_GRACE: Duration = Duration::from_millis(120);
    const RECONNECT_BACKOFF_MS: c_int = 5_000;

    #[repr(C)]
    struct PollFd {
        fd: c_int,
        events: c_short,
        revents: c_short,
    }

    #[repr(C)]
    struct SockAddrHeader {
        sa_len: u8,
        sa_family: u8,
    }

    #[repr(C)]
    struct SockAddrIn {
        sin_len: u8,
        sin_family: u8,
        sin_port: u16,
        sin_addr: [u8; 4],
        sin_zero: [u8; 8],
    }

    #[repr(C)]
    struct SockAddrIn6 {
        sin6_len: u8,
        sin6_family: u8,
        sin6_port: u16,
        sin6_flowinfo: u32,
        sin6_addr: [u8; 16],
        sin6_scope_id: u32,
    }

    type DNSServiceBrowseReply = extern "C" fn(
        sd_ref: DNSServiceRef,
        flags: DNSServiceFlags,
        interface_index: u32,
        error_code: DNSServiceErrorType,
        service_name: *const c_char,
        regtype: *const c_char,
        reply_domain: *const c_char,
        context: *mut c_void,
    );

    type DNSServiceResolveReply = extern "C" fn(
        sd_ref: DNSServiceRef,
        flags: DNSServiceFlags,
        interface_index: u32,
        error_code: DNSServiceErrorType,
        fullname: *const c_char,
        hosttarget: *const c_char,
        port: u16,
        txt_len: u16,
        txt_record: *const u8,
        context: *mut c_void,
    );

    type DNSServiceGetAddrInfoReply = extern "C" fn(
        sd_ref: DNSServiceRef,
        flags: DNSServiceFlags,
        interface_index: u32,
        error_code: DNSServiceErrorType,
        hostname: *const c_char,
        address: *const c_void,
        ttl: u32,
        context: *mut c_void,
    );

    unsafe extern "C" {
        fn DNSServiceBrowse(
            sd_ref: *mut DNSServiceRef,
            flags: DNSServiceFlags,
            interface_index: u32,
            regtype: *const c_char,
            domain: *const c_char,
            callback: DNSServiceBrowseReply,
            context: *mut c_void,
        ) -> DNSServiceErrorType;

        fn DNSServiceResolve(
            sd_ref: *mut DNSServiceRef,
            flags: DNSServiceFlags,
            interface_index: u32,
            name: *const c_char,
            regtype: *const c_char,
            domain: *const c_char,
            callback: DNSServiceResolveReply,
            context: *mut c_void,
        ) -> DNSServiceErrorType;

        fn DNSServiceGetAddrInfo(
            sd_ref: *mut DNSServiceRef,
            flags: DNSServiceFlags,
            interface_index: u32,
            protocol: DNSServiceProtocol,
            hostname: *const c_char,
            callback: DNSServiceGetAddrInfoReply,
            context: *mut c_void,
        ) -> DNSServiceErrorType;

        fn DNSServiceRefSockFD(sd_ref: DNSServiceRef) -> c_int;
        fn DNSServiceProcessResult(sd_ref: DNSServiceRef) -> DNSServiceErrorType;
        fn DNSServiceRefDeallocate(sd_ref: DNSServiceRef);

        fn poll(fds: *mut PollFd, nfds: u32, timeout: c_int) -> c_int;
        pub(super) fn pipe(fds: *mut c_int) -> c_int;
        pub(super) fn close(fd: c_int) -> c_int;
    }

    /// RAII wrapper ensuring a POSIX file descriptor is closed even on early return or panic.
    pub(super) struct OwnedFd(c_int);

    impl OwnedFd {
        pub(super) fn new(fd: c_int) -> Self {
            Self(fd)
        }

        pub(super) fn as_raw_fd(&self) -> c_int {
            self.0
        }
    }

    impl Drop for OwnedFd {
        fn drop(&mut self) {
            if self.0 >= 0 {
                // SAFETY: `self.0` is exclusively owned by this RAII guard and closed once.
                unsafe {
                    close(self.0);
                }
                self.0 = -1;
            }
        }
    }

    /// RAII raw-pointer owner for C callback contexts allocated via [`Box::into_raw`].
    ///
    /// Keeps the allocation behind a raw `*mut T` (never an active `Box<T>` with `noalias`) for
    /// the entire lifetime of any `DNSServiceRef` holding the pointer, satisfying Rust Stacked
    /// Borrows / Tree Borrows aliasing rules. Always declare `OwnedRawBox` **before**
    /// [`OwnedDnsServiceRef`] so `DNSServiceRefDeallocate` runs strictly before `Box::from_raw`.
    struct OwnedRawBox<T>(*mut T);

    impl<T> OwnedRawBox<T> {
        fn new(value: T) -> Self {
            Self(Box::into_raw(Box::new(value)))
        }

        fn as_void_ptr(&self) -> *mut c_void {
            self.0.cast::<c_void>()
        }

        /// # Safety
        /// Caller must ensure no C callback is concurrently accessing `self.0` (i.e. only called
        /// on the single owner thread outside `DNSServiceProcessResult`).
        unsafe fn as_ref(&self) -> &T {
            // SAFETY: `self.0` was created by `Box::into_raw` and remains valid until `Drop`.
            unsafe { &*self.0 }
        }

        /// # Safety
        /// Caller must ensure no C callback is concurrently accessing `self.0` (i.e. only called
        /// on the single owner thread outside `DNSServiceProcessResult`).
        unsafe fn as_mut(&mut self) -> &mut T {
            // SAFETY: `self.0` was created by `Box::into_raw` and remains valid until `Drop`.
            unsafe { &mut *self.0 }
        }
    }

    impl<T> Drop for OwnedRawBox<T> {
        fn drop(&mut self) {
            if !self.0.is_null() {
                // SAFETY: Every `OwnedDnsServiceRef` referencing `self.0` is dropped first; we
                // reclaim the `Box::into_raw` allocation exactly once.
                unsafe {
                    drop(Box::from_raw(self.0));
                }
                self.0 = ptr::null_mut();
            }
        }
    }

    fn is_eintr() -> bool {
        std::io::Error::last_os_error().kind() == std::io::ErrorKind::Interrupted
    }

    struct OwnedDnsServiceRef(DNSServiceRef);

    impl OwnedDnsServiceRef {
        fn sock_fd(&self) -> c_int {
            // SAFETY: `self.0` is a live `DNSServiceRef` obtained from a successful `DNSService*` call.
            unsafe { DNSServiceRefSockFD(self.0) }
        }

        fn process_result(&self) -> DNSServiceErrorType {
            // SAFETY: `self.0` is live and only accessed on the single owner thread.
            unsafe { DNSServiceProcessResult(self.0) }
        }
    }

    impl Drop for OwnedDnsServiceRef {
        fn drop(&mut self) {
            if !self.0.is_null() {
                // SAFETY: `self.0` is exclusively owned by this RAII guard and deallocated once.
                unsafe { DNSServiceRefDeallocate(self.0) };
                self.0 = ptr::null_mut();
            }
        }
    }

    enum BrowseEvent {
        Add {
            service_name: String,
            regtype: String,
            domain: String,
            interface_index: u32,
        },
        Remove {
            service_name: String,
            interface_index: u32,
        },
    }

    struct BrowseContext {
        events: Vec<BrowseEvent>,
    }

    extern "C" fn browse_callback(
        _sd_ref: DNSServiceRef,
        flags: DNSServiceFlags,
        interface_index: u32,
        error_code: DNSServiceErrorType,
        service_name: *const c_char,
        regtype: *const c_char,
        reply_domain: *const c_char,
        context: *mut c_void,
    ) {
        let _ = std::panic::catch_unwind(|| {
            if error_code != K_DNS_SERVICE_ERR_NO_ERROR
                || service_name.is_null()
                || regtype.is_null()
                || reply_domain.is_null()
                || context.is_null()
            {
                return;
            }
            // SAFETY: `context` points to a live `BrowseContext` on the caller's stack frame
            // that strictly outlives the `OwnedDnsServiceRef` invoking this callback.
            let ctx = unsafe { &mut *(context.cast::<BrowseContext>()) };
            // SAFETY: `mDNSResponder` guarantees NUL-terminated UTF-8/ASCII C strings for the
            // duration of the callback.
            let name = unsafe { CStr::from_ptr(service_name) }
                .to_string_lossy()
                .into_owned();
            let reg = unsafe { CStr::from_ptr(regtype) }
                .to_string_lossy()
                .into_owned();
            let dom = unsafe { CStr::from_ptr(reply_domain) }
                .to_string_lossy()
                .into_owned();

            if (flags & K_DNS_SERVICE_FLAGS_ADD) != 0 {
                ctx.events.push(BrowseEvent::Add {
                    service_name: name,
                    regtype: reg,
                    domain: dom,
                    interface_index,
                });
            } else {
                ctx.events.push(BrowseEvent::Remove {
                    service_name: name,
                    interface_index,
                });
            }
        });
    }

    struct ResolveContext {
        hosttarget: Option<String>,
        done: bool,
    }

    extern "C" fn resolve_callback(
        _sd_ref: DNSServiceRef,
        _flags: DNSServiceFlags,
        _interface_index: u32,
        error_code: DNSServiceErrorType,
        _fullname: *const c_char,
        hosttarget: *const c_char,
        _port: u16,
        _txt_len: u16,
        _txt_record: *const u8,
        context: *mut c_void,
    ) {
        let _ = std::panic::catch_unwind(|| {
            if context.is_null() {
                return;
            }
            // SAFETY: `context` points to a live `ResolveContext` strictly outliving the ref.
            let ctx = unsafe { &mut *(context.cast::<ResolveContext>()) };
            if error_code == K_DNS_SERVICE_ERR_NO_ERROR && !hosttarget.is_null() {
                // SAFETY: `hosttarget` is a NUL-terminated C string valid during the callback.
                let host = unsafe { CStr::from_ptr(hosttarget) }
                    .to_string_lossy()
                    .into_owned();
                if !host.is_empty() {
                    ctx.hosttarget = Some(host);
                }
            }
            ctx.done = true;
        });
    }

    struct AddrInfoContext {
        addresses: Vec<IpAddr>,
        more_coming: bool,
        first_addr_at: Option<Instant>,
    }

    extern "C" fn addrinfo_callback(
        _sd_ref: DNSServiceRef,
        flags: DNSServiceFlags,
        _interface_index: u32,
        error_code: DNSServiceErrorType,
        _hostname: *const c_char,
        address: *const c_void,
        _ttl: u32,
        context: *mut c_void,
    ) {
        let _ = std::panic::catch_unwind(|| {
            if context.is_null() {
                return;
            }
            // SAFETY: `context` points to a live `AddrInfoContext` strictly outliving the ref.
            let ctx = unsafe { &mut *(context.cast::<AddrInfoContext>()) };
            ctx.more_coming = (flags & K_DNS_SERVICE_FLAGS_MORE_COMING) != 0;

            if error_code != K_DNS_SERVICE_ERR_NO_ERROR
                || (flags & K_DNS_SERVICE_FLAGS_ADD) == 0
                || address.is_null()
            {
                return;
            }

            // SAFETY: `address` is a valid BSD `struct sockaddr` pointer provided by `mDNSResponder`.
            let hdr = unsafe { ptr::read_unaligned(address.cast::<SockAddrHeader>()) };
            let parsed = match hdr.sa_family {
                AF_INET if usize::from(hdr.sa_len) >= std::mem::size_of::<SockAddrIn>() => {
                    // SAFETY: `sa_family == AF_INET` and `sa_len` covers `SockAddrIn`.
                    let sin = unsafe { ptr::read_unaligned(address.cast::<SockAddrIn>()) };
                    Some(IpAddr::V4(Ipv4Addr::from(sin.sin_addr)))
                }
                AF_INET6 if usize::from(hdr.sa_len) >= std::mem::size_of::<SockAddrIn6>() => {
                    // SAFETY: `sa_family == AF_INET6` and `sa_len` covers `SockAddrIn6`.
                    let sin6 = unsafe { ptr::read_unaligned(address.cast::<SockAddrIn6>()) };
                    Some(IpAddr::V6(Ipv6Addr::from(sin6.sin6_addr)))
                }
                _ => None,
            };

            if let Some(ip) = parsed
                && !ip.is_loopback()
                && !ip.is_unspecified()
            {
                if ctx.first_addr_at.is_none() {
                    ctx.first_addr_at = Some(Instant::now());
                }
                ctx.addresses.push(ip);
            }
        });
    }

    fn wait_interruptible(wake_read_fd: c_int, timeout_ms: c_int) -> bool {
        let deadline = Instant::now() + Duration::from_millis(timeout_ms.max(0) as u64);
        loop {
            let remaining = deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                return false;
            }
            let wait_ms = remaining.as_millis().min(c_int::MAX as u128) as c_int;
            let mut pfds = [PollFd {
                fd: wake_read_fd,
                events: POLLIN,
                revents: 0,
            }];
            // SAFETY: `pfds` points to 1 valid `PollFd`.
            let rc = unsafe { poll(pfds.as_mut_ptr(), 1, wait_ms) };
            if rc < 0 {
                if is_eintr() {
                    continue;
                }
                return false;
            }
            return rc > 0 && (pfds[0].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL)) != 0;
        }
    }

    fn resolve_service_host(
        service_name: &str,
        regtype: &str,
        domain: &str,
        interface_index: u32,
        shutdown_flag: &AtomicBool,
        wake_read_fd: c_int,
    ) -> Option<String> {
        let c_name = CString::new(service_name).ok()?;
        let c_reg = CString::new(regtype).ok()?;
        let c_dom = CString::new(domain).ok()?;

        // Declared before `owned_ref` so `DNSServiceRefDeallocate` always runs before freeing `ctx`.
        let mut ctx = OwnedRawBox::new(ResolveContext {
            hosttarget: None,
            done: false,
        });
        let mut raw_ref: DNSServiceRef = ptr::null_mut();
        // SAFETY: All C strings are NUL-terminated; `ctx` is a raw heap allocation that strictly
        // outlives `owned_ref`.
        let err = unsafe {
            DNSServiceResolve(
                &mut raw_ref,
                0,
                interface_index,
                c_name.as_ptr(),
                c_reg.as_ptr(),
                c_dom.as_ptr(),
                resolve_callback,
                ctx.as_void_ptr(),
            )
        };
        if err != K_DNS_SERVICE_ERR_NO_ERROR || raw_ref.is_null() {
            return None;
        }
        let owned_ref = OwnedDnsServiceRef(raw_ref);
        let sock_fd = owned_ref.sock_fd();
        if sock_fd < 0 {
            return None;
        }

        let deadline = Instant::now() + RESOLVE_TIMEOUT;
        while !shutdown_flag.load(Ordering::Acquire) {
            // SAFETY: Single-threaded owner accessing `ctx` outside `DNSServiceProcessResult`.
            if unsafe { ctx.as_ref().done } {
                break;
            }
            let remaining = deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                break;
            }
            let timeout_ms = remaining.as_millis().min(c_int::MAX as u128) as c_int;
            let mut pfds = [
                PollFd {
                    fd: sock_fd,
                    events: POLLIN,
                    revents: 0,
                },
                PollFd {
                    fd: wake_read_fd,
                    events: POLLIN,
                    revents: 0,
                },
            ];
            // SAFETY: `pfds` points to 2 valid `PollFd` entries.
            let rc = unsafe { poll(pfds.as_mut_ptr(), 2, timeout_ms) };
            if rc < 0 {
                if is_eintr() {
                    continue;
                }
                break;
            }
            if rc == 0 {
                break;
            }
            if (pfds[1].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL)) != 0 {
                break;
            }
            if (pfds[0].revents & (POLLERR | POLLHUP | POLLNVAL)) != 0 {
                break;
            }
            if (pfds[0].revents & POLLIN) != 0
                && owned_ref.process_result() != K_DNS_SERVICE_ERR_NO_ERROR
            {
                break;
            }
        }

        drop(owned_ref);
        // SAFETY: `owned_ref` has been deallocated; no further C callbacks can touch `ctx`.
        unsafe { ctx.as_mut().hosttarget.take() }
    }

    fn resolve_host_addresses(
        hosttarget: &str,
        interface_index: u32,
        shutdown_flag: &AtomicBool,
        wake_read_fd: c_int,
    ) -> Vec<IpAddr> {
        let Ok(c_host) = CString::new(hosttarget) else {
            return Vec::new();
        };

        // Declared before `owned_ref` so `DNSServiceRefDeallocate` always runs before freeing `ctx`.
        let mut ctx = OwnedRawBox::new(AddrInfoContext {
            addresses: Vec::new(),
            more_coming: false,
            first_addr_at: None,
        });
        let mut raw_ref: DNSServiceRef = ptr::null_mut();
        // SAFETY: `c_host` is NUL-terminated; `ctx` is a raw heap allocation strictly outliving
        // `owned_ref`.
        let err = unsafe {
            DNSServiceGetAddrInfo(
                &mut raw_ref,
                0,
                interface_index,
                K_DNS_SERVICE_PROTOCOL_IPV4 | K_DNS_SERVICE_PROTOCOL_IPV6,
                c_host.as_ptr(),
                addrinfo_callback,
                ctx.as_void_ptr(),
            )
        };
        if err != K_DNS_SERVICE_ERR_NO_ERROR || raw_ref.is_null() {
            return Vec::new();
        }
        let owned_ref = OwnedDnsServiceRef(raw_ref);
        let sock_fd = owned_ref.sock_fd();
        if sock_fd < 0 {
            return Vec::new();
        }

        let hard_deadline = Instant::now() + ADDRINFO_TIMEOUT;
        while !shutdown_flag.load(Ordering::Acquire) {
            // SAFETY: Single-threaded owner inspecting `ctx` outside `DNSServiceProcessResult`.
            let (has_v4, has_v6, more_coming, first_addr_at) = unsafe {
                let c = ctx.as_ref();
                (
                    c.addresses.iter().any(IpAddr::is_ipv4),
                    c.addresses.iter().any(IpAddr::is_ipv6),
                    c.more_coming,
                    c.first_addr_at,
                )
            };
            if has_v4 && has_v6 && !more_coming {
                break;
            }
            let effective_deadline = match (first_addr_at, more_coming) {
                (Some(first), false) => hard_deadline.min(first + ADDRINFO_DUAL_STACK_GRACE),
                _ => hard_deadline,
            };
            let remaining = effective_deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                break;
            }
            let timeout_ms = remaining.as_millis().min(c_int::MAX as u128) as c_int;
            let mut pfds = [
                PollFd {
                    fd: sock_fd,
                    events: POLLIN,
                    revents: 0,
                },
                PollFd {
                    fd: wake_read_fd,
                    events: POLLIN,
                    revents: 0,
                },
            ];
            // SAFETY: `pfds` points to 2 valid `PollFd` entries.
            let rc = unsafe { poll(pfds.as_mut_ptr(), 2, timeout_ms) };
            if rc < 0 {
                if is_eintr() {
                    continue;
                }
                break;
            }
            if rc == 0 {
                break;
            }
            if (pfds[1].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL)) != 0 {
                break;
            }
            if (pfds[0].revents & (POLLERR | POLLHUP | POLLNVAL)) != 0 {
                break;
            }
            if (pfds[0].revents & POLLIN) != 0
                && owned_ref.process_result() != K_DNS_SERVICE_ERR_NO_ERROR
            {
                break;
            }
        }

        drop(owned_ref);
        // SAFETY: `owned_ref` has been deallocated; no further C callbacks can touch `ctx`.
        let raw_addrs = unsafe { std::mem::take(&mut ctx.as_mut().addresses) };
        order_and_dedup_ip_candidates(raw_addrs)
    }

    pub(super) fn run_bonjour_watch_loop(
        endpoints: Arc<Mutex<BTreeMap<(String, u32), BonjourMobileEndpoint>>>,
        wake_notify: Arc<tokio::sync::Notify>,
        shutdown_flag: Arc<AtomicBool>,
        wake_read_fd: c_int,
    ) {
        let Ok(c_regtype) = CString::new(MOBDEV2_REGTYPE) else {
            return;
        };
        let Ok(c_domain) = CString::new(LOCAL_DOMAIN) else {
            return;
        };

        let mut last_woke_by_service: BTreeMap<String, Instant> = BTreeMap::new();

        while !shutdown_flag.load(Ordering::Acquire) {
            // Declared before `owned_browse` so `DNSServiceRefDeallocate` always runs first.
            let mut browse_ctx = OwnedRawBox::new(BrowseContext { events: Vec::new() });
            let mut raw_ref: DNSServiceRef = ptr::null_mut();
            // SAFETY: C strings are NUL-terminated; `browse_ctx` is a raw heap allocation
            // strictly outliving `owned_browse`.
            let err = unsafe {
                DNSServiceBrowse(
                    &mut raw_ref,
                    0,
                    0,
                    c_regtype.as_ptr(),
                    c_domain.as_ptr(),
                    browse_callback,
                    browse_ctx.as_void_ptr(),
                )
            };
            if err != K_DNS_SERVICE_ERR_NO_ERROR || raw_ref.is_null() {
                if wait_interruptible(wake_read_fd, RECONNECT_BACKOFF_MS) {
                    break;
                }
                continue;
            }
            let owned_browse = OwnedDnsServiceRef(raw_ref);
            let browse_fd = owned_browse.sock_fd();
            if browse_fd < 0 {
                drop(owned_browse);
                if wait_interruptible(wake_read_fd, RECONNECT_BACKOFF_MS) {
                    break;
                }
                continue;
            }

            while !shutdown_flag.load(Ordering::Acquire) {
                let mut pfds = [
                    PollFd {
                        fd: browse_fd,
                        events: POLLIN,
                        revents: 0,
                    },
                    PollFd {
                        fd: wake_read_fd,
                        events: POLLIN,
                        revents: 0,
                    },
                ];
                // SAFETY: `pfds` points to 2 valid `PollFd` entries; `-1` blocks with 0% CPU until
                // `mDNSResponder` delivers an event or shutdown closes `wake_write_fd` (`POLLHUP`).
                let rc = unsafe { poll(pfds.as_mut_ptr(), 2, -1) };
                if rc < 0 {
                    if is_eintr() {
                        continue;
                    }
                    break;
                }
                if (pfds[1].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL)) != 0 {
                    break;
                }
                if (pfds[0].revents & (POLLERR | POLLHUP | POLLNVAL)) != 0 {
                    break;
                }
                if (pfds[0].revents & POLLIN) != 0 {
                    if owned_browse.process_result() != K_DNS_SERVICE_ERR_NO_ERROR {
                        break;
                    }
                    // SAFETY: Single-threaded owner draining queued events strictly outside
                    // `DNSServiceProcessResult`.
                    let drained = unsafe { std::mem::take(&mut browse_ctx.as_mut().events) };
                    for ev in drained {
                        if shutdown_flag.load(Ordering::Acquire) {
                            break;
                        }
                        match ev {
                            BrowseEvent::Remove {
                                service_name,
                                interface_index,
                            } => {
                                if let Ok(mut guard) = endpoints.lock() {
                                    guard.remove(&(service_name, interface_index));
                                }
                            }
                            BrowseEvent::Add {
                                service_name,
                                regtype,
                                domain,
                                interface_index,
                            } => {
                                let Some(host) = resolve_service_host(
                                    &service_name,
                                    &regtype,
                                    &domain,
                                    interface_index,
                                    &shutdown_flag,
                                    wake_read_fd,
                                ) else {
                                    continue;
                                };
                                let addresses = resolve_host_addresses(
                                    &host,
                                    interface_index,
                                    &shutdown_flag,
                                    wake_read_fd,
                                );
                                if addresses.is_empty() {
                                    continue;
                                }
                                let endpoint = BonjourMobileEndpoint {
                                    wifi_mac: extract_wifi_mac_from_service_name(&service_name),
                                    service_name: service_name.clone(),
                                    interface_index,
                                    addresses,
                                };
                                if let Ok(mut guard) = endpoints.lock() {
                                    guard.insert((service_name.clone(), interface_index), endpoint);
                                }
                                let now = Instant::now();
                                if last_woke_by_service.len() > 64 {
                                    last_woke_by_service.retain(|_, prev| {
                                        now.saturating_duration_since(*prev)
                                            < PER_SERVICE_WAKE_DEBOUNCE
                                    });
                                }
                                let should_wake = last_woke_by_service.get(&service_name).is_none_or(
                                    |prev| now.saturating_duration_since(*prev) >= PER_SERVICE_WAKE_DEBOUNCE,
                                );
                                if should_wake {
                                    last_woke_by_service.insert(service_name, now);
                                    wake_notify.notify_one();
                                }
                            }
                        }
                    }
                }
            }

            drop(owned_browse);
            if shutdown_flag.load(Ordering::Acquire) {
                break;
            }
            if let Ok(mut guard) = endpoints.lock() {
                guard.clear();
            }
            last_woke_by_service.clear();
            if wait_interruptible(wake_read_fd, RECONNECT_BACKOFF_MS) {
                break;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};

    use super::*;

    #[test]
    fn extracts_lowercase_wifi_mac_from_apple_mobdev2_service_names() {
        assert_eq!(
            extract_wifi_mac_from_service_name(
                "B6:48:27:CA:73:F8@fe80::b448:27ff:feca:73f8-supportsRP-26._apple-mobdev2._tcp.local."
            ),
            Some("b6:48:27:ca:73:f8".to_string())
        );
        assert_eq!(
            extract_wifi_mac_from_service_name("aa:e4:f2:b5:32:9e@fe80::1-supportsRP-26"),
            Some("aa:e4:f2:b5:32:9e".to_string())
        );
        assert_eq!(extract_wifi_mac_from_service_name("not-a-mac@fe80::1"), None);
        assert_eq!(extract_wifi_mac_from_service_name("b6:48:27:ca:73@fe80::1"), None);
        assert_eq!(extract_wifi_mac_from_service_name("zz:48:27:ca:73:f8@fe80::1"), None);
    }

    #[test]
    fn orders_and_deduplicates_bonjour_ip_candidates_ipv4_first() {
        let ips = vec![
            IpAddr::V6("fe80::8ab:df6d:23dc:43ef".parse::<Ipv6Addr>().unwrap()),
            IpAddr::V4(Ipv4Addr::LOCALHOST),
            IpAddr::V6(Ipv6Addr::LOCALHOST),
            IpAddr::V6(Ipv6Addr::UNSPECIFIED),
            IpAddr::V4(Ipv4Addr::UNSPECIFIED),
            IpAddr::V6("fd7a::12".parse::<Ipv6Addr>().unwrap()),
            IpAddr::V4(Ipv4Addr::new(192, 168, 118, 90)),
            IpAddr::V4(Ipv4Addr::new(192, 168, 118, 90)),
        ];

        let ordered = order_and_dedup_ip_candidates(ips);
        assert_eq!(
            ordered,
            vec![
                IpAddr::V4(Ipv4Addr::new(192, 168, 118, 90)),
                IpAddr::V6("fd7a::12".parse::<Ipv6Addr>().unwrap()),
                IpAddr::V6("fe80::8ab:df6d:23dc:43ef".parse::<Ipv6Addr>().unwrap()),
            ]
        );
    }
}
