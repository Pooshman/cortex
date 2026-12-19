# Encrypted, capacity-isolated /tmp dataset recreated empty on every boot under cortex/sys/tmp.
{ config, pkgs, ... }:
let
  zfs = "${config.boot.zfs.package}/sbin/zfs";
  dataset = "cortex/sys/tmp";
  state = "/run/cortex-tmp";
  maxMiB = 32768;
  minMiB = 4096;
  poolReserveMiB = 32768;
in {
  boot.initrd.systemd.services.cortex-tmp = {
    description = "Recreate /tmp dataset empty under cortex/sys";
    after = [ "cortex-sys.service" ];
    before = [ "sysroot-tmp.mount" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      StandardOutput = "journal+console";
      StandardError = "journal+console";
    };
    script = ''
      set -uo pipefail
      mkdir -p ${state}
      stay() { echo "cortex-tmp: $1; /tmp stays on root" >&2; exit 0; }
      [ "$(${zfs} get -H -o value keystatus cortex/sys)" = available ] || stay "cortex/sys is locked"
      ${zfs} destroy -r ${dataset} 2>/dev/null || ! ${zfs} list -H ${dataset} >/dev/null 2>&1 || stay "could not destroy ${dataset}"
      avail=$(${zfs} get -Hp -o value available cortex/sys 2>/dev/null) || stay "could not read available space"
      case "$avail" in ""|*[!0-9]*) stay "unreadable available space ($avail)" ;; esac
      avail_mib=$(( avail / 1048576 ))
      headroom=$(( avail_mib - ${toString poolReserveMiB} ))
      [ "$headroom" -ge ${toString minMiB} ] || stay "low pool headroom (''${avail_mib} MiB free)"
      size_mib=$headroom
      [ "$size_mib" -gt ${toString maxMiB} ] && size_mib=${toString maxMiB}
      size_bytes=$(( size_mib * 1048576 ))
      ${zfs} create -o mountpoint=legacy -o quota="$size_bytes" -o reservation="$size_bytes" -o atime=off -o sync=disabled \
        -o setuid=off -o devices=off -o com.sun:auto-snapshot=false ${dataset} || stay "could not create ${dataset}"
      [ "$(${zfs} get -H -o value encryptionroot ${dataset})" = cortex/sys ] || stay "${dataset} not under cortex/sys"
      mkdir -p ${state}/m
      mount -t zfs ${dataset} ${state}/m || stay "could not mount ${dataset}"
      chmod 1777 ${state}/m || { umount ${state}/m 2>/dev/null || true; stay "could not chmod ${dataset}"; }
      umount ${state}/m || stay "could not unmount ${dataset}"
      rmdir ${state}/m; touch ${state}/ok
    '';
  };

  boot.initrd.systemd.mounts = [{
    what = dataset;
    where = "/sysroot/tmp";
    type = "zfs";
    options = "noatime,nosuid,nodev,x-initrd.mount";
    wantedBy = [ "initrd-fs.target" ];
    before = [ "initrd-fs.target" ];
    wants = [ "cortex-tmp.service" ];
    after = [ "cortex-tmp.service" "sysroot.mount" ];
    unitConfig = {
      DefaultDependencies = false;
      ConditionPathExists = "${state}/ok";
    };
  }];
}
