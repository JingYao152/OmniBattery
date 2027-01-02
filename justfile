# Unified 5-Command Developer Interface — OmniBattery (Poteto v3)
# Standard commands across every repository: setup | fmt | lint | test | verify

set shell := ["bash", "-euo", "pipefail", "-c"]

default:
    @just --list

# 1. Bootstrap local git hooks, permissions, and CODEOWNERS sync
setup:
    chmod +x .githooks/pre-commit .githooks/commit-msg .githooks/pre-push scripts/check-brain-integrity.sh scripts/agent-lane.sh scripts/sync-codeowners.py scripts/verify-all.sh
    git config core.hooksPath .githooks
    python3 ./scripts/sync-codeowners.py --write
    @echo "[OK] OmniBattery local hooks (.githooks) and CODEOWNERS synced."

# 2. Tier-3 Auto-format Rust workspace code
fmt:
    cargo fmt --all

# 3. Tier-1 Static zero-write governance, OpenSpec, CODEOWNERS & Rust check
lint:
    ./scripts/check-brain-integrity.sh --mode project
    python3 ./scripts/sync-codeowners.py --check
    if command -v openspec >/dev/null 2>&1; then openspec validate --all --strict; fi
    cargo fmt --all -- --check
    cargo check --workspace --all-targets

# 4. Tier-2 Fast isolated Rust unit & doc tests (use `just verify` for full 8-gate Swift 6 + Mach-O presubmit)
test:
    cargo test --workspace --all-features
    ./scripts/update-cask.sh --self-test

# 5. Full 8-gate presubmit verification (OpenSpec + Rust + SPDX + Swift 6 Release + Mach-O zero-network)
verify:
    ./scripts/check-brain-integrity.sh --mode project
    python3 ./scripts/sync-codeowners.py --check
    ./scripts/verify-all.sh
    @echo "[OK] VERIFIED_COMMIT_SHA=$(git rev-parse HEAD)"

sync-owners:
    python3 ./scripts/sync-codeowners.py --write

lanes:
    ./scripts/agent-lane.sh list
