# cortex-sops-recover <checkout> [anchor] [dir], as root; then paste the recovery identity (AGE-SECRET-KEY-...) and
# press Ctrl-D. After a TPM clear, or on new hardware, with the recovery key alone (secrets/README.md, "Recovery"):
# 1. makes a new host key, sealed to this TPM;
# 2. installs every secret for this boot, decrypted with the recovery identity, and restarts their consumers;
# 3. re-encrypts the checkout's role files to the new host recipient, ready for a pull request.
# Once that merges and comin delivers it, the host decrypts with its own key again, unattended. The identity is
# shredded when this exits. anchor and dir default to the laptop's: cortex and host/nixos/secrets.
set -euo pipefail
repo=$(cd "$1" && pwd) anchor=${2:-cortex} dir=${3:-host/nixos/secrets}
run=/run/life-os-sops
umask 077
mkdir -p "$run"
trap 'shred -u "$run/recovery" 2>/dev/null || true' EXIT
cat >"$run/recovery"
grep -q '^AGE-SECRET-KEY-' "$run/recovery" || { echo "cortex-sops-recover: that is not an age identity" >&2; exit 1; }
grep -q "&$anchor age1" "$repo/.sops.yaml" || { echo "cortex-sops-recover: no &$anchor key in $repo/.sops.yaml" >&2; exit 1; }
new=$(cortex-sops-host-key --replace)
echo "new host recipient: $new"
systemctl reset-failed sops-install-secrets.service 2>/dev/null || true
systemctl restart sops-install-secrets.service
echo "secrets installed for this boot with the recovery identity"
sed -i "s|&$anchor age1[a-z0-9]*|\&$anchor $new|" "$repo/.sops.yaml"
for f in "$repo/$dir"/*.sops.yaml; do
  (cd "$repo" && SOPS_AGE_KEY_FILE=$run/recovery sops updatekeys -y "${f#"$repo"/}")
done
chown --reference="$repo" "$repo/.sops.yaml" "$repo/$dir"/*.sops.yaml
systemctl reset-failed comin.service life-os-gate.service 2>/dev/null || true
systemctl restart comin.service
echo "re-encrypted to $new in $repo: commit .sops.yaml and $dir, and open the pull request"
