# Migrating Cortex and Mac off `life-os`

Follow this order **after** `homeBase` is live on `https://homebase.poosh.dev`:

## 1. GitHub cleanup (manual in GitHub web UI)

1. Rename existing `Pooshman/cortex` (your old Cortex Alerts Xcode app) to **`Pooshman/cortex-alerts`** and archive it (**Settings → Danger Zone → Archive**).
2. Create a new private repo **`Pooshman/cortex`** (empty, no README) and push this folder:
   ```bash
   cd ~/src/cortex
   git remote add origin git@github-personal:Pooshman/cortex.git
   git push -u origin main
   ```
3. Once Step 2 below succeeds, archive **`Pooshman/life-os`** (**Settings → Danger Zone → Archive**) so full history stays safe without running CI or daemons.

## 2. Switch Cortex to this slim flake (safe, instant rollback)

1. Test live first (activates in RAM without changing boot entries):
   ```bash
   cd ~/src/cortex
   bash scripts/deploy.sh test
   ```
2. Verify everything works:
   - `curl -fsS https://homebase.poosh.dev/health` returns `{"status":"ok"}`.
   - `ssh cortex-purush 'systemctl is-active homebase nginx tailscaled sshd && free -h'` (RAM usage should drop dramatically once Workshop/Forge VMs stop!).
   - `ssh cortex-purush 'sudo systemctl start cortex-dns.service'` syncs `poosh.dev` DNS cleanly.
3. Commit as a signed Secure Boot generation:
   ```bash
   bash scripts/deploy.sh switch
   ```
4. Reboot once when convenient to confirm clean TPM unlock + Secure Boot + `homeBase` auto-start.

## 3. Untether your Mac from `life-os` / `nix-darwin`

Do this **after** Cortex is switched so `homebase.poosh.dev` is already independent:

1. Stop `life-os` Mac `comin` & LaunchAgents, replace the read-only Nix symlinks for `~/.ssh/config` and `~/.config/git/config` with plain files (keeping your `cortex` / `cortex-purush` Touch ID entry + `Include config.local` and your `tailscale` shim), remove `~/.local/bin/{gh,life,capacity,life-os-archive}`, and run `gh auth login` (or rely on your Touch ID SSH key `github-personal`).
2. Optionally uninstall `nix-darwin` cleanly (`sudo /run/current-system/sw/bin/darwin-uninstaller`) so your Mac goes back to plain macOS + Homebrew with zero background Nix/comin daemons.

## 4. Reclaim dead ZFS storage on Cortex (only after verifying!)

Once the new Cortex generation has booted cleanly:

- Inspect before destroying anything: `ssh cortex-purush 'zfs list -o name,used,mountpoint'`
- Safe to destroy immediately (pure CI / retired VMs):
  - `cortex/ci` (~120 GiB — old Forge CI)
  - `cortex/workshop` (~77 GiB — old Workshop VM)
  - `cortex/agents` (~71 GiB — old `agent-box` container, verify nothing personal inside first)
- Audit before destroying:
  - `cortex/ubuntu-old` (~181 GiB)
  - `cortex/life` (~130 GiB — already backed up to Drive; verify nothing needed before removing)
