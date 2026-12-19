# cortex-sops-put <role-file> <key> < value > new-role-file
# Encrypts one secret into a role's sops file, to the recipients /.sops.yaml names for that path (the host and the
# recovery recipient), and writes the whole new file to standard output: it holds no plain text, so it is committed.
# A new role file needs only the public recipients, so any user can make one. Adding to an existing file keeps its
# other secrets, which needs this host's key, so root.
set -euo pipefail
file=$(realpath -m "$1") key=$2
here=$(dirname "$file"); while [ ! -d "$here" ]; do here=$(dirname "$here"); done
repo=$(git -C "$here" rev-parse --show-toplevel)
umask 077
# Stage plaintext key and secret material only on a verified tmpfs/ramfs directory, never on-disk /tmp or a disk-backed XDG_RUNTIME_DIR.
is_ram_fs() {
  local fstype
  fstype=$(stat -f -c '%T' "$1" 2>/dev/null || true)
  [ "$fstype" = tmpfs ] || [ "$fstype" = ramfs ]
}
stage_dir=""
for cand in /run "${XDG_RUNTIME_DIR:-}" /dev/shm; do
  if [ -n "$cand" ] && [ -d "$cand" ] && [ -w "$cand" ] && is_ram_fs "$cand"; then
    stage_dir=$cand
    break
  fi
done
if [ -z "$stage_dir" ]; then
  echo "cortex-sops-put: no writable tmpfs/ramfs staging directory (/run, XDG_RUNTIME_DIR, /dev/shm)" >&2
  exit 1
fi
d=$(mktemp -d -p "$stage_dir" cortex-sops-put.XXXXXX)
trap 'shred -u "$d"/* 2>/dev/null || true; rm -rf "$d"' EXIT
cat >"$d/value"
[ -s "$d/value" ] || { echo "cortex-sops-put: empty value" >&2; exit 1; }
if [ -e "$file" ]; then
  systemd-creds decrypt --name=host-age /var/lib/life-os/sops/host-age.cred "$d/key"
  SOPS_AGE_KEY_FILE=$d/key sops decrypt --output-type json "$file" >"$d/plain"
else
  echo '{}' >"$d/plain"
fi
jq --arg k "$key" --rawfile v "$d/value" '.[$k] = $v' "$d/plain" >"$d/new" && mv "$d/new" "$d/plain"
cd "$repo"   # sops reads the recipients from the checkout's /.sops.yaml
sops encrypt --filename-override "${file#"$repo"/}" --input-type json --output-type yaml "$d/plain"
