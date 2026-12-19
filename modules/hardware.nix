# Cortex laptop hardware (ASUS i9-13980HX, Intel VMD NVMe, 990 PRO 2 TB + Micron 1 TB).
{ lib, modulesPath, pkgs, ... }:
{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  boot.initrd.availableKernelModules = [ "vmd" "xhci_pci" "thunderbolt" "nvme" "usb_storage" "uas" "sd_mod" ];
  boot.kernelModules = [ "kvm-intel" ];
  hardware.cpu.intel.updateMicrocode = true;
  hardware.enableRedistributableFirmware = true;
  hardware.graphics.enable = true;

  # Share Ubuntu's hostId so ZFS imports cleanly without -f.
  networking.hostId = "007f0101";
  networking.firewall.extraInputRules = ''ip saddr 192.168.8.0/24 tcp dport 22 accept comment "LAN ssh fallback"'';

  # Shared ESP on Micron disk + Ubuntu boot menu entry.
  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/92D9-A6A9";
    fsType = "vfat";
    options = [ "fmask=0077" "dmask=0077" "noauto" "x-systemd.automount" "x-systemd.idle-timeout=60" ];
  };
  boot.loader.systemd-boot.extraEntries."ubuntu.conf" = ''
    title Ubuntu (Micron disk)
    efi /EFI/ubuntu/shimx64.efi
    sort-key zz-ubuntu
  '';

  # External Samsung T7 data drive (optional, root-only when attached).
  fileSystems."/mnt/t7" = {
    device = "/dev/disk/by-uuid/cc126fdc-1cfd-4677-8782-9a3e958c1201";
    fsType = "ext4";
    options = [ "nofail" "noatime" "nosuid" "nodev" "noexec" "x-systemd.device-timeout=10s" ];
  };
  systemd.tmpfiles.rules = [ "z /mnt/t7 0700 root root -" ];

  # Battery health: hold charge at 60% and shut down cleanly on critical power.
  systemd.services.battery-limit = {
    description = "Hold laptop battery charge threshold at 60%";
    wantedBy = [ "multi-user.target" "post-resume.target" ];
    after = [ "post-resume.target" ];
    unitConfig.ConditionPathExists = "/sys/class/power_supply/BAT0/charge_control_end_threshold";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "/bin/sh -c 'echo 60 > /sys/class/power_supply/BAT0/charge_control_end_threshold'";
    };
  };
  services.upower = {
    enable = true;
    percentageLow = 15;
    percentageCritical = 8;
    percentageAction = 5;
    criticalPowerAction = "PowerOff";
  };
  systemd.services.upower.wantedBy = [ "multi-user.target" ];

  # Thermal sanity: cap single-core turbo at 4.8 GHz so package temps stay under 90 C.
  systemd.services.cortex-boost-cap = {
    description = "Cap CPU boost at 4.8 GHz to keep thermals under 90 C";
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.bash}/bin/bash ${../scripts/boost-cap.sh} apply";
      ExecStop = "${pkgs.bash}/bin/bash ${../scripts/boost-cap.sh} reset";
    };
  };

  # Disk SMART monitoring and hardware error logging.
  services.smartd = {
    enable = true;
    autodetect = true;
  };
  hardware.rasdaemon = {
    enable = true;
    record = true;
  };
}
