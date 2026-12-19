#!/usr/bin/env bash
# Deploy this flake directly to Cortex using your Touch ID SSH key (`cortex-purush`) + sudo.
# Usage:
#   bash scripts/deploy.sh test     # activate live without writing a boot entry (safe first try)
#   bash scripts/deploy.sh switch   # activate live and write signed Secure Boot generation
set -euo pipefail

MODE="${1:-test}"
if [ "$MODE" != "test" ] && [ "$MODE" != "switch" ] && [ "$MODE" != "boot" ] && [ "$MODE" != "dry-build" ]; then
  echo "usage: $0 [test|switch|boot|dry-build]" >&2
  exit 2
fi

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
HOST="${CORTEX_HOST:-cortex-purush}"
REMOTE_DIR="/tmp/cortex-flake"

echo "Syncing flake to ${HOST}:${REMOTE_DIR}..."
rsync -az --delete \
  --exclude '.git' \
  --exclude 'result' \
  --exclude 'result-*' \
  "${REPO_DIR}/" "${HOST}:${REMOTE_DIR}/"

echo "Running nixos-rebuild ${MODE} on ${HOST}..."
ssh -t "${HOST}" "sudo nixos-rebuild ${MODE} --flake path:${REMOTE_DIR}#cortex"
