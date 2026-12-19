# cortex-sops-host-key [--replace], as root: makes this host's age key, seals it to the TPM and the host secret
# (tpm2+host, bound to no PCR, so firmware and Secure Boot changes leave it working) as
# /var/lib/life-os/sops/host-age.cred, and prints its public recipient, which goes into /.sops.yaml. The private key is
# plain text only for a moment, in a root-only folder in /run. A replaced key is kept beside it, never deleted.
set -euo pipefail
state=/var/lib/life-os/sops cred=/var/lib/life-os/sops/host-age.cred
if [ -e "$cred" ] && [ "${1:-}" != --replace ]; then
  echo "cortex-sops-host-key: $cred exists (recipient $(cat "$state/host-age.pub")); --replace makes a new one" >&2; exit 1
fi
umask 077
mkdir -p "$state"
d=$(mktemp -d -p /run)
trap 'shred -u "$d"/* 2>/dev/null; rmdir "$d"' EXIT
# Classic X25519 host key to stay compatible with classic /etc/life-os/recovery.age.pub under age 1.4+.
if age-keygen --help 2>&1 | grep -q -- '-pq=false'; then
  age-keygen -pq=false -o "$d/key" 2>/dev/null
else
  age-keygen -o "$d/key" 2>/dev/null
fi
age-keygen -y -o "$d/pub" "$d/key"
systemd-creds encrypt --with-key=tpm2+host --tpm2-pcrs= --name=host-age "$d/key" "$cred.new"
systemd-creds decrypt --name=host-age "$cred.new" - | cmp -s - "$d/key" ||
  { rm -f "$cred.new"; echo "cortex-sops-host-key: the sealed key does not decrypt back" >&2; exit 1; }
[ ! -e "$cred" ] || mv "$cred" "$cred.replaced-$(date -u +%Y%m%dT%H%M%SZ)"
mv "$cred.new" "$cred"
cp "$d/pub" "$state/host-age.pub"
cat "$state/host-age.pub"
