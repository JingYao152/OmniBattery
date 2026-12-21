# Design: Zero-TCC Vendor Conflict Surfacing & Deterministic Malformed Corpus

## Isolation & Architecture
1. **Strict Write Fence**: Modify ONLY `crates/hub-core-fork/**` and `crates/omnibattery-core/src/**`. Keep `crates/omnibattery-core/include/omnibattery_core.h`, `Cargo.toml`, `deny.toml`, and `macos/**` completely untouched.
2. **Safety & Backward Compatibility**:
   - Never terminate or signal any external process; perform strictly read-only process-name matching on poll timeout/failure.
   - Serialize `conflict_process` with `#[serde(default, skip_serializing_if = "Option::is_none")]` so Swift's `JSONDecoder` continues decoding `UnifiedSnapshot` seamlessly with zero C-header mutation.
