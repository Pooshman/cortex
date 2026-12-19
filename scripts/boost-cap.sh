#!/usr/bin/env bash
# CPU boost cap (host/DESIGN.md, "Health and resources": keep CPU below 90 °C under load). Run by root from
# life-os-boost-cap. `apply` caps every CPU's scaling_max_freq at CAP_KHZ, or its own maximum if that is lower (the
# E-cores' 4.0 GHz); `reset` puts each CPU's own maximum back.
# Why (16 Nov 2026, sampled each second on Cortex): at a load of about 1.5 the package jumped 58 -> 95 °C within a
# second while 2-6 P-cores boosted to 5.2-5.6 GHz, and fell back within 1-2 s. It is light-thread turbo at the top
# voltage bins, not sustained power: 10 minutes on all 32 threads held 64-66 °C (host/limits/README.md, 10 Nov).
# CPUFREQ_ROOT and CAP_KHZ are settable so the test can drive it with a fake sysfs.
set -eu
root=${CPUFREQ_ROOT:-/sys/devices/system/cpu} cap=${CAP_KHZ:-4800000} mode=${1:-apply}
case "$mode" in apply|reset) ;; *) echo "usage: boost-cap.sh apply|reset" >&2; exit 2 ;; esac
n=0
for d in "$root"/cpu[0-9]*/cpufreq; do
  [ -w "$d/scaling_max_freq" ] || continue
  own=$(cat "$d/cpuinfo_max_freq") want=$own
  if [ "$mode" = apply ] && [ "$cap" -lt "$own" ]; then want=$cap; fi
  echo "$want" > "$d/scaling_max_freq"
  [ "$(cat "$d/scaling_max_freq")" = "$want" ] || { echo "$d: scaling_max_freq did not take $want" >&2; exit 1; }
  n=$((n + 1))
done
echo "boost-cap $mode: $n CPUs, cap $([ "$mode" = apply ] && echo "$((cap / 1000)) MHz" || echo "each CPU's own maximum")"
