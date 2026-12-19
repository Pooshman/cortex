#!/usr/bin/env bash
# ZFS module parameters, set live (configuration.nix zfs-params). `apply k=v...` writes and verifies each declared value;
# `reset k=v...` writes each given module default back, so a revert that drops a parameter also restores it: the old
# unit's ExecStop runs on the switch. PARAM_ROOT is settable so the test can use a fake parameter directory.
set -eu
root=${PARAM_ROOT:-/sys/module/zfs/parameters} mode=${1:-}; shift || true
case "$mode" in apply|reset) ;; *) echo "usage: zfs-params.sh apply|reset k=v..." >&2; exit 2 ;; esac
for kv in "$@"; do
  k=${kv%%=*} v=${kv#*=}
  echo "$v" > "$root/$k"
  [ "$(cat "$root/$k")" = "$v" ] || { echo "$k did not take $v" >&2; exit 1; }
done
echo "zfs-params $mode: $*"
