# Ephemeral ZFS root (cortex/sys/root rolled back to @blank at every boot) + persisted state under /persist.
# Reuses Cortex's existing TPM-sealed cortex/sys key so zero re-sealing or pool migration is needed.
{ config, lib, pkgs, ... }:
let
  sys = "cortex/sys";
  dir = directory: mode: { inherit directory mode; inInitrd = true; };
  link = file: { inherit file; inInitrd = true; how = "symlink"; configureParent = true; };
  zfs = "${config.boot.zfs.package}/sbin/zfs";
  initrdMount = where: dataset: {
    what = "${sys}/${dataset}";
    where = "/sysroot${where}";
    type = "zfs";
    options = "noatime,x-initrd.mount";
    requiredBy = [ "initrd-fs.target" ];
    before = [ "initrd-fs.target" ];
    after = [ "cortex-sys.service" "sysroot.mount" ];
    requires = [ "cortex-sys.service" ];
    unitConfig.DefaultDependencies = false;
  };
in {
  fileSystems."/" = {
    device = "${sys}/root";
    fsType = "zfs";
    options = [ "noatime" ];
  };
  boot.initrd.systemd.mounts = [
    (initrdMount "/nix" "nix")
    (initrdMount "/persist" "persist")
  ];

  # Unlock cortex/sys via TPM (fallback: console escrow passphrase in Apple Passwords) and roll back root@blank.
  boot.initrd.systemd.services.cortex-sys = {
    description = "Unlock cortex/sys, verify encryption root, and roll back root@blank";
    requiredBy = [ "sysroot.mount" ];
    before = [ "sysroot.mount" ];
    after = [ "zfs-import-cortex.service" "systemd-ask-password-console.service" ];
    requires = [ "zfs-import-cortex.service" ];
    unitConfig = {
      DefaultDependencies = false;
      FailureAction = "reboot";
    };
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      TimeoutStartSec = "40min";
      StandardOutput = "journal+console";
      StandardError = "journal+console";
    };
    script = ''
      set -uo pipefail
      umask 077
      k=/run/cortex-sys/key; mkdir -p /run/cortex-sys
      wipe() { shred -u /run/cortex-sys/* 2>/dev/null || true; }
      open=false
      for _ in $(seq 15); do [ -e /dev/tpmrm0 ] && break; sleep 1; done
      if [ ! -e /dev/tpmrm0 ]; then
        echo "cortex-sys: no TPM after 15 s"
      elif ${zfs} get -H -o value life-os:sys-key ${sys} | base64 -d >/run/cortex-sys/cred 2>/dev/null &&
         timeout 30 systemd-creds decrypt --name=sys-key /run/cortex-sys/cred "$k" && ${zfs} load-key -L "file://$k" ${sys}; then
        open=true
      fi
      wipe
      $open || echo "cortex-sys: TPM did not unlock; enter escrow copy (Apple Passwords, \"Cortex system key (raw, base64)\")"
      for _ in 1 2 3; do
        $open && break
        systemd-ask-password --timeout=200 "Cortex system key (raw base64):" | base64 -d >"$k" &&
          ${zfs} load-key -L "file://$k" ${sys} && open=true
        wipe
      done
      $open || { echo "cortex-sys: no key opened ${sys}; refusing to boot" >&2; exit 1; }
      for d in root nix persist; do
        [ "$(${zfs} get -H -o value encryptionroot ${sys}/$d)" = ${sys} ] &&
        [ "$(${zfs} get -H -o value keystatus ${sys}/$d)" = available ] ||
          { echo "cortex-sys: ${sys}/$d not unlocked under ${sys}; refusing to boot" >&2; exit 1; }
      done
      ${zfs} rollback -r ${sys}/root@blank || exit 1
    '';
  };

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "cortex-sys-key" (builtins.readFile ../scripts/sys-key.sh))
    pkgs.mkpasswd
  ];

  # Hourly + daily snapshots of /persist (covers /var/lib/homebase, keys, certs, Tailscale).
  services.sanoid = {
    enable = true;
    interval = "*:0/15";
    datasets."${sys}/persist" = {
      autosnap = true;
      autoprune = true;
      hourly = 24;
      daily = 14;
      monthly = 3;
    };
  };

  preservation = {
    enable = true;
    preserveAt."/persist" = {
      directories = [
        (dir "/etc/credstore.encrypted" "0700")
        (dir "/etc/NetworkManager/system-connections" "0700")
        (dir "/var/lib/sbctl" "0700")
        (dir "/var/lib/life-os" "0700")    # keeps existing /var/lib/life-os/sops/host-age.cred
        (dir "/var/lib/passwords" "0700")
        (dir "/var/lib/acme" "0755")
        (dir "/var/lib/tailscale" "0700")
        (dir "/var/lib/nixos" "0755")
        (dir "/var/lib/systemd" "0755")
        (dir "/var/lib/NetworkManager" "0755")
        (dir "/var/lib/rasdaemon" "0755")
        (dir "/var/lib/upower" "0755")
        (dir "/var/lib/lastlog" "0755")
        (dir "/var/log" "0755")
        (dir "/home" "0755")
      ] ++ lib.optionals (config.users.users ? homebase && config.users.groups ? homebase) [
        { directory = "/var/lib/homebase"; mode = "0750"; user = "homebase"; group = "homebase"; inInitrd = false; }
      ] ++ lib.optionals (config.users.users ? whatsapp && config.users.groups ? whatsapp) [
        { directory = "/var/lib/whatsapp"; mode = "0750"; user = "whatsapp"; group = "whatsapp"; inInitrd = false; }
      ];
      files = [
        (link "/etc/machine-id")
        (link "/etc/ssh/ssh_host_ed25519_key")
        (link "/etc/ssh/ssh_host_ed25519_key.pub")
        (link "/etc/ssh/ssh_host_rsa_key")
        (link "/etc/ssh/ssh_host_rsa_key.pub")
      ];
    };
  };

  boot.initrd.systemd.tmpfiles.settings.preservation."/sysroot/persist/etc/machine-id".f = {
    argument = "uninitialized";
  };
  systemd.services.systemd-machine-id-commit = {
    unitConfig.ConditionPathIsMountPoint = [ "" "/persist/etc/machine-id" ];
    serviceConfig.ExecStart = [ "" "${config.systemd.package}/bin/systemd-machine-id-setup --commit --root /persist" ];
  };

  # Declarative users with persisted sudo password hash for pooshman.
  users.mutableUsers = false;
  users.users.pooshman.hashedPasswordFile = "/var/lib/passwords/pooshman";
}
