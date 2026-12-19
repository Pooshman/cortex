#!/usr/bin/env bash
# cortex-sys-key: the key of cortex/sys, the encrypted system (root, /nix, /persist; host/EPHEMERAL-ROOT.md).
# The raw key is sealed to this TPM by systemd-creds, and the sealed blob is kept on the pool itself, as the user
# property life-os:sys-key of cortex/sys, so the initrd finds it right after importing the pool. Without the TPM, the
# initrd asks for the escrow copy in Purush's Apple Passwords ("Cortex system key (raw, base64)").
#   cortex-sys-key init <pcrs> <escrow-dir> [adopted]   create cortex/sys (once). Writes <escrow-dir>/sys-key.escrow
#                                                        (raw, base64) and sys-key.age (to the recovery recipient).
#                                                        `adopted`: a fresh install, nothing to copy from an ext4 root
#   cortex-sys-key reseal <pcrs>                         re-seal to other PCRs ("" for none), while this TPM still opens it
#   cortex-sys-key reseal-escrow <pcrs>                  the same from the escrow text on standard input
#   cortex-sys-key status
set -euo pipefail
sys=${CORTEX_SYS:-cortex/sys}
umask 077
d=$(mktemp -d -p /run)
trap 'shred -u "$d"/* 2>/dev/null || true; rmdir "$d"' EXIT
seal() {   # seal <pcrs>: $d/key -> the pool property, then check that it opens back to the same key
  systemd-creds encrypt --with-key=tpm2 --tpm2-pcrs="$1" --name=sys-key "$d/key" "$d/cred"
  zfs set life-os:sys-key="$(base64 -w0 "$d/cred")" life-os:sys-key-sha256="$(sha256sum <"$d/key" | cut -c1-64)" "$sys"
  zfs get -H -o value life-os:sys-key "$sys" | base64 -d | systemd-creds decrypt --name=sys-key - "$d/back"
  cmp -s "$d/key" "$d/back" || { echo "cortex-sys-key: the sealed key does not open back" >&2; exit 1; }
  echo "sealed the $sys key to PCRs '${1}'"
}
case ${1:-status} in
init)
  pcrs=$2 escrow=$3
  ! zfs list -H "$sys" >/dev/null 2>&1 || { echo "$sys exists; refusing" >&2; exit 1; }
  [ -e /dev/tpmrm0 ] || { echo "no TPM" >&2; exit 1; }
  head -c 32 /dev/urandom >"$d/key"
  zfs create -o encryption=aes-256-gcm -o keyformat=raw -o keylocation="file://$d/key" \
    -o canmount=off -o mountpoint=none "$sys"
  zfs set keylocation=prompt "$sys"
  zfs create -o mountpoint=legacy -o refquota=8G "$sys/root"
  zfs snapshot "$sys/root@blank"
  zfs create -o mountpoint=legacy "$sys/nix"
  zfs create -o mountpoint=legacy "$sys/persist"
  seal "$pcrs"
  [ "${4:-}" = adopted ] && zfs set life-os:root=adopted "$sys"
  mkdir -p "$escrow"
  base64 -w0 "$d/key" >"$escrow/sys-key.escrow" && chmod 0400 "$escrow/sys-key.escrow"
  if command -v age >/dev/null; then   # the installer has none: install.sh makes the age copy on the installed system
    age -r "$(cat "${CORTEX_RECOVERY_RECIPIENT_FILE:-/etc/life-os/recovery.age.pub}")" -o "$escrow/sys-key.age" "$d/key"
  fi
  zfs unload-key "$sys"   # nothing mounts it before the next boot's initrd
  echo "escrow: $escrow/sys-key.escrow (into Apple Passwords, then shred) and $escrow/sys-key.age"
  echo SYSDONE ;;
reseal)
  zfs get -H -o value life-os:sys-key "$sys" | base64 -d | systemd-creds decrypt --name=sys-key - "$d/key"
  seal "$2" ;;
reseal-escrow)
  base64 -d >"$d/key"
  # the hash of a random 256-bit key tells nothing about it, and tells a wrong paste from the right one
  [ "$(sha256sum <"$d/key" | cut -c1-64)" = "$(zfs get -H -o value life-os:sys-key-sha256 "$sys")" ] ||
    { echo "cortex-sys-key: that is not the $sys key" >&2; exit 1; }
  seal "$2" ;;
status)
  zfs get -H -o name,property,value encryption,encryptionroot,keystatus,life-os:root "$sys" "$sys/root" "$sys/nix" "$sys/persist" ;;
esac
