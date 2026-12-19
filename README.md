# Cortex

Minimal, boring NixOS configuration for **Cortex** (ASUS i9-13980HX personal home server).

No Forge CI VM, no Harmonia cache, no AI merge gate, no custom delivery daemon, no Rust kernel. Just the solid host plumbing:

- **Secure Boot + TPM-unlocked encrypted ZFS** (`lanzaboote`, ephemeral `cortex/sys/root` rolled back on boot, `/persist` bind mounts, `sanoid` snapshots, isolated `/tmp`)
- **Networking & DNS** (Tailscale, key-only SSH + Touch ID `sudo`, nftables firewall, Cloudflare DNSControl for `poosh.dev`)
- **Services** (`homeBase` at `https://homebase.poosh.dev` behind tailnet-only `nginx` + Let's Encrypt DNS-01 TLS + daily `02:15` atomic backups)
- **Hardware care** (60% battery charge cap, 4.8 GHz CPU boost cap, `smartd`, `rasdaemon`, `upower`)

## Layout

- `flake.nix` — NixOS system entrypoint (`nixosConfigurations.cortex`)
- `modules/configuration.nix` — Core NixOS, ZFS, Tailscale, SSH, `pooshman` user, Nix GC
- `modules/hardware.nix` — Laptop hardware, `/boot` ESP + Ubuntu entry, `/mnt/t7`, battery/thermal limits
- `modules/persist.nix` — Ephemeral root TPM unlock + `/persist` declarations
- `modules/sudo.nix` — Touch ID (`pam_rssh`) + password fallback `sudo`
- `modules/secrets.nix` — `sops-nix` using Cortex's TPM-sealed age key
- `modules/dns.nix` & `dns/dnsconfig.js` — Cloudflare DNS for `poosh.dev`
- `modules/homebase.nix` — `homeBase` personal store runtime, tailnet HTTPS, daily backup
- `modules/tmp.nix` — Capacity-isolated encrypted `/tmp` dataset

## Deploy

Always test live first (`test`), then write a signed boot entry (`switch`):

```bash
bash scripts/deploy.sh test
bash scripts/deploy.sh switch
```

Rollback is instant: pick the previous signed generation in systemd-boot, or run `sudo /nix/var/nix/profiles/system-<N>-link/bin/switch-to-configuration switch`.

## Companion repos

- **`Pooshman/homebase`** — Personal store app, web UI, MCP server (deploys directly into `/var/lib/homebase/app` without NixOS rebuilds)
- **`Pooshman/agent-config`** — AI rules and skills
