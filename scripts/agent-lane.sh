#!/usr/bin/env bash
# Multi-Agent Parallel Worktree & OpenSpec Lane Manager for OmniBattery.
# Usage:
#   ./scripts/agent-lane.sh list
#   ./scripts/agent-lane.sh spawn <claude|codex|gemini|human> <lane-slug> [type]
#   ./scripts/agent-lane.sh teardown <lane-slug>

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WT_ROOT="$(cd "${ROOT_DIR}/.." && pwd)/OmniBattery-worktrees"

cmd="${1:-list}"

case "${cmd}" in
  list)
    echo "=== Active Git Worktrees ==="
    git -C "${ROOT_DIR}" worktree list
    echo ""
    echo "=== OpenSpec Parallel Changes ==="
    (cd "${ROOT_DIR}" && openspec list)
    ;;
  spawn)
    agent="${2:?Missing agent name (claude|codex|gemini|human)}"
    slug="${3:?Missing lane slug (e.g. lane-a-hid-24g-drivers)}"
    kind="${4:-feat}"
    branch="${agent}/${kind}/${slug}"
    target="${WT_ROOT}/${slug}"
    mkdir -p "${WT_ROOT}"
    if [[ -d "${target}" ]]; then
      echo "[INFO] Worktree already exists at ${target}"
    else
      git -C "${ROOT_DIR}" worktree add -b "${branch}" "${target}" main
      echo "[OK] Spawned isolated worktree: ${target} (branch: ${branch})"
    fi
    if [[ -d "${ROOT_DIR}/openspec/changes/${slug}" ]]; then
      echo "=== Bound OpenSpec Change Status (${slug}) ==="
      (cd "${target}" && openspec status --change "${slug}")
    fi
    ;;
  teardown)
    slug="${2:?Missing lane slug to teardown}"
    target="${WT_ROOT}/${slug}"
    if [[ ! -d "${target}" ]]; then
      echo "[WARN] No worktree at ${target}"
      exit 0
    fi
    if [[ -n "$(git -C "${target}" status --porcelain)" ]]; then
      echo "[ERR] Worktree ${target} has uncommitted changes; refusing teardown." >&2
      exit 1
    fi
    branch="$(git -C "${target}" rev-parse --abbrev-ref HEAD)"
    git -C "${ROOT_DIR}" worktree remove "${target}"
    echo "[OK] Removed worktree ${target} (branch ${branch} preserved until merged)."
    ;;
  *)
    echo "Usage: $0 {list|spawn <agent> <lane-slug> [type]|teardown <lane-slug>}" >&2
    exit 1
    ;;
esac
