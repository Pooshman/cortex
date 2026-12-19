#!/usr/bin/env bash
# cortex-reseal [7|none] [--escrow]: seal the life key, and the system key of cortex/sys, to this TPM again, bound to
# PCR 7 (the default) or to no PCR. The system key is its owner's (`cortex-sys-key`, sys-key.sh); with --escrow only the
# life key is read from standard input, and the system key's escrow goes through `cortex-sys-key reseal-escrow 7`.
# The key comes from the current credential, which this TPM unseals while PCR 7 still matches, or with --escrow from
# standard input: the base64 escrow text from Apple Passwords, then Ctrl-D. Before writing anything it proves the key
# opens cortex/life (`zfs load-key -n`), then writes the new credential beside the old, checks it decrypts back, and
# swaps it in. Then it loads the key and mounts /life.
# PCR 7 changes when Secure Boot is turned on or off, keys are enrolled, or a firmware or dbx update changes them:
# `cortex-reseal none` while the old state still unseals, make the change, reboot, then `cortex-reseal` (SECURE-BOOT.md).
set -euo pipefail
pcrs=7 from=tpm
for a in "$@"; do
  case $a in 7) pcrs=7 ;; none) pcrs= ;; --escrow) from=escrow ;; *) echo "usage: cortex-reseal [7|none] [--escrow]" >&2; exit 2 ;; esac
done
cred=/etc/credstore.encrypted/life-key.cred ds=cortex/life
if [ "$from" = tpm ] && command -v cortex-sys-key >/dev/null && zfs list -H cortex/sys >/dev/null 2>&1; then
  cortex-sys-key reseal "$pcrs" || { echo "cortex-reseal: the system key did not re-seal; nothing else changed" >&2; exit 1; }
fi
umask 077
d=$(mktemp -d -p /run)
trap 'shred -u "$d"/* 2>/dev/null; rmdir "$d"' EXIT
if [ "$from" = escrow ]; then
  base64 -d >"$d/k"
else
  systemd-creds decrypt --name=life-key "$cred" "$d/k" ||
    { echo "cortex-reseal: this TPM no longer unseals $cred; run: cortex-reseal ${pcrs:-none} --escrow" >&2; exit 1; }
fi
[ "$(stat -c %s "$d/k")" = 32 ] || { echo "cortex-reseal: the key is not 32 bytes" >&2; exit 1; }
zfs load-key -n -L "file://$d/k" "$ds" >/dev/null || { echo "cortex-reseal: that key does not open $ds" >&2; exit 1; }
systemd-creds encrypt --with-key=tpm2 --tpm2-pcrs="$pcrs" --name=life-key "$d/k" "$cred.new"
systemd-creds decrypt --name=life-key "$cred.new" - | cmp -s - "$d/k" ||
  { rm -f "$cred.new"; echo "cortex-reseal: the new credential does not decrypt back" >&2; exit 1; }
mv "$cred.new" "$cred"
systemctl reset-failed life-key.service 2>/dev/null || true
systemctl restart life-key.service
zfs mount -a
echo "life-key sealed to PCR ${pcrs:-none}; $ds $(zfs get -H -o value keystatus "$ds"), mounted $(zfs get -H -o value mounted "$ds")"
