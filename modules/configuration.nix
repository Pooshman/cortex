# Core Cortex NixOS host configuration.
# Minimal, boring, durable personal server: Secure Boot + TPM ZFS, Tailscale, SSH, DNS, HTTPS, homeBase.
{ config, lib, pkgs, self, ... }:
let
  pool = "cortex";
  zfs = config.boot.zfs.package;
  zfsParams = {
    zfs_arc_max = 4096 * 1024 * 1024;
    zfs_dirty_data_max = 1024 * 1024 * 1024;
    zfs_arc_dnode_limit_percent = 25;
  };
  zfsDefaults = { zfs_arc_dnode_limit_percent = 10; };
  zfsArgs = ps: lib.concatStringsSep " " (lib.mapAttrsToList (k: v: "${k}=${toString v}") ps);
in {
  imports = [
    ./persist.nix
    ./tmp.nix
    ./sudo.nix
    ./secrets.nix
    ./dns.nix
    ./homebase.nix
    ./whatsapp.nix
    ./backup.nix
    ./work.nix
  ];

  system.stateVersion = "26.05";
  system.configurationRevision = self.rev or self.dirtyRev or "dirty";
  networking.hostName = "cortex";
  time.timeZone = "America/Los_Angeles";

  # Signed Secure Boot entries via Lanzaboote (keys live in /persist/var/lib/sbctl).
  boot.lanzaboote = {
    enable = true;
    pkiBundle = "/var/lib/sbctl";
    configurationLimit = 10;
  };
  boot.loader.systemd-boot = {
    enable = lib.mkForce false;
    editor = false;
  };
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.timeout = 5;
  boot.kernelParams = [ "boot.panic_on_fail" "panic=10" ];

  # Kernel and ZFS (6.18 LTS + ZFS 2.4).
  boot.kernelPackages = pkgs.linuxPackages_6_18;
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.extraPools = [ pool ];
  boot.zfs.forceImportRoot = false;
  boot.zfs.requestEncryptionCredentials = false;
  boot.extraModprobeConfig = "options zfs ${zfsArgs zfsParams}";

  systemd.services.zfs-params = {
    description = "Apply declared ZFS module parameters live";
    wantedBy = [ "multi-user.target" ];
    after = [ "zfs-import.target" ];
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.bash}/bin/bash ${../scripts/zfs-params.sh} apply ${zfsArgs zfsParams}";
      ExecStop = "${pkgs.bash}/bin/bash ${../scripts/zfs-params.sh} reset ${zfsArgs zfsDefaults}";
    };
  };
  services.zfs.autoScrub.enable = true;
  services.zfs.trim.enable = true;

  # Optional: unlock legacy cortex/life dataset if its TPM credential is still present (safe until audited/retired).
  systemd.services.life-key = {
    description = "Unlock legacy cortex/life ZFS dataset from TPM credential if present";
    wantedBy = [ "zfs-mount.service" ];
    before = [ "zfs-mount.service" ];
    after = [ "zfs-import.target" "tpm2.target" ];
    wants = [ "tpm2.target" ];
    unitConfig = {
      DefaultDependencies = false;
      ConditionPathExists = "/etc/credstore.encrypted/life-key.cred";
    };
    path = [ zfs ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      LoadCredentialEncrypted = "life-key:/etc/credstore.encrypted/life-key.cred";
    };
    script = ''
      if zfs list -H ${pool}/life >/dev/null 2>&1; then
        [ "$(zfs get -H -o value keystatus ${pool}/life)" = available ] || zfs load-key ${pool}/life
      fi
    '';
  };

  # Network: Tailscale primary, SSH key-only, nftables firewall.
  networking.networkmanager.enable = true;
  networking.nftables.enable = true;
  networking.firewall = {
    enable = true;
    trustedInterfaces = [ "tailscale0" ];
  };
  services.tailscale = {
    enable = true;
    openFirewall = true;
  };
  services.openssh = {
    enable = true;
    openFirewall = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  # Single human admin account (Touch ID or sudo password).
  users.users.pooshman = {
    isNormalUser = true;
    uid = 1000;
    extraGroups = [ "wheel" "networkmanager" "video" "render" ];
    openssh.authorizedKeys.keys = builtins.filter (s: s != "") (lib.splitString "\n" (lib.fileContents ../keys/pooshman.pub));
  };

  # Nix daemon & automatic weekly GC.
  # Keep trusted-users strictly root-only so pooshman's sudo Touch ID boundary stays real.
  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    allowed-users = [ "root" "pooshman" "work" ];
    trusted-users = [ "root" ];
    auto-optimise-store = true;
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };

  zramSwap = {
    enable = true;
    memoryPercent = 25;
    algorithm = "zstd";
  };
  programs.nix-ld.enable = true;

  environment.systemPackages = with pkgs; [
    git jq tmux htop ripgrep fd curl rsync sqlite age restic rclone
    pciutils usbutils smartmontools tpm2-tools parted dosfstools sbctl
    (writeShellScriptBin "cortex-reseal" (builtins.readFile ../scripts/reseal.sh))
  ];
}
