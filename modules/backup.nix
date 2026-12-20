# Encrypted off-site backup of homeBase (+ tokens + Secure Boot keys) to Google Drive via restic + rclone.
# Uses existing sops role "backup" (secrets/backup.sops.yaml) and writes to a dedicated Drive repo
# (drive:homebase-backup/restic) completely isolated from legacy life-os backups.
{ config, lib, pkgs, ... }:
let
  declared = builtins.pathExists (config.cortex.secrets.dir + "/backup.sops.yaml");
  repo = "rclone:drive:homebase-backup/restic";
  backupScript = pkgs.writeShellApplication {
    name = "homebase-offsite-backup";
    runtimeInputs = with pkgs; [ restic rclone curl coreutils ];
    text = ''
      set -euo pipefail
      export RESTIC_REPOSITORY="${repo}"
      export RESTIC_PASSWORD_FILE="$CREDENTIALS_DIRECTORY/restic-password"
      export RESTIC_CACHE_DIR="/var/lib/homebase/backups/.restic-cache"
      export RCLONE_DRIVE_USE_TRASH="false"

      # rclone refreshes OAuth tokens into its config file, so stage a private writable copy in RuntimeDirectory.
      RCLONE_CONF="$RUNTIME_DIRECTORY/rclone.conf"
      install -m 0600 "$CREDENTIALS_DIRECTORY/rclone-conf" "$RCLONE_CONF"
      export RCLONE_CONFIG="$RCLONE_CONF"

      # Resolve the latest symlink so restic backs up the real completed backup directory, not just a symlink.
      LATEST="$(readlink -f /var/lib/homebase/backups/latest)"
      test -f "$LATEST/hub.sqlite"

      mkdir -p "$RESTIC_CACHE_DIR"
      if ! restic snapshots >/dev/null 2>&1; then
        restic init
      fi

      PATHS=("$LATEST")
      [ -f /var/lib/homebase/data/tokens.json ] && PATHS+=(/var/lib/homebase/data/tokens.json)
      [ -d /var/lib/sbctl ] && PATHS+=(/var/lib/sbctl)

      restic backup --tag homebase --host cortex "''${PATHS[@]}"
      restic forget --prune --tag homebase --keep-daily 14 --keep-weekly 8 --keep-monthly 12

      if [ -s "$CREDENTIALS_DIRECTORY/healthchecks-url" ]; then
        hc_url="$(cat "$CREDENTIALS_DIRECTORY/healthchecks-url")"
        printf 'url = "%s"\n' "$hc_url" | curl -fsS -m 10 --retry 3 -o /dev/null --data-raw "homebase offsite backup ok" -K - || true
      fi
    '';
  };
in {
  config = lib.mkIf declared {
    cortex.secrets.catalog = {
      restic-drive-password = { role = "backup"; };
      rclone-drive-conf = { role = "backup"; };
      healthchecks-backup-url = { role = "backup"; };
    };

    systemd.services.homebase-offsite-backup = {
      description = "Encrypted off-site restic backup of homeBase to Google Drive";
      after = [ "network-online.target" "sops-install-secrets.service" "homebase-backup.service" ];
      wants = [ "network-online.target" ];
      unitConfig.ConditionPathExists = "/var/lib/homebase/backups/latest/hub.sqlite";
      serviceConfig = {
        Type = "oneshot";
        RuntimeDirectory = "homebase-offsite-backup";
        RuntimeDirectoryMode = "0700";
        PrivateTmp = true;
        LoadCredential = [
          "restic-password:${config.sops.secrets.restic-drive-password.path}"
          "rclone-conf:${config.sops.secrets.rclone-drive-conf.path}"
          "healthchecks-url:${config.sops.secrets.healthchecks-backup-url.path}"
        ];
        ExecStart = "${backupScript}/bin/homebase-offsite-backup";
      };
    };

    # Runs at 02:30, 15 minutes after the 02:15 local online SQLite backup finishes.
    systemd.timers.homebase-offsite-backup = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "02:30";
        Persistent = true;
        RandomizedDelaySec = "5m";
      };
    };
  };
}
