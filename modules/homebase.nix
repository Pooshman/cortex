# homeBase (Pooshman/homebase): minimal sovereign personal store on loopback behind tailnet-only nginx (homebase.poosh.dev).
# NixOS owns the user, runtime, persistence (/var/lib/homebase), TLS, and daily local backups.
# App code deploys directly from Pooshman/homebase into /var/lib/homebase/app without NixOS rebuilds.
{ config, lib, pkgs, ... }:
let
  domain = "homebase.poosh.dev";
  declared = builtins.pathExists (config.cortex.secrets.dir + "/dns.sops.yaml");
  baseDir = "/var/lib/homebase";
  appDir = "${baseDir}/app";
  dataDir = "${baseDir}/data";
  backupDir = "${baseDir}/backups";
  tailnetOnly = ''
    allow 100.64.0.0/10;
    allow fd7a:115c:a1e0::/48;
    deny all;
  '';
  listen = [
    { addr = "0.0.0.0"; port = 443; ssl = true; }
    { addr = "[::]"; port = 443; ssl = true; }
  ];
  backupScript = pkgs.writeShellApplication {
    name = "homebase-backup";
    runtimeInputs = [ pkgs.bash pkgs.coreutils pkgs.findutils ];
    text = ''
      set -euo pipefail
      export HUB_DATA_DIR="${dataDir}"
      export HUB_BACKUP_DIR="${backupDir}"
      "${appDir}/scripts/backup.sh"
      today="$(date +%Y-%m-%d)"
      test -f "${backupDir}/$today/hub.sqlite"
      ln -sfn "$today" "${backupDir}/.latest.tmp"
      mv -Tf "${backupDir}/.latest.tmp" "${backupDir}/latest"
    '';
  };
in {
  users.groups.homebase = { };
  users.users.homebase = {
    isSystemUser = true;
    group = "homebase";
    home = baseDir;
  };
  users.users.pooshman.extraGroups = [ "homebase" ];
  users.users.pooshman.packages = [ pkgs.uv pkgs.python3 pkgs.rsync ];

  systemd.tmpfiles.rules = [
    "d ${baseDir} 0750 homebase homebase -"
    "d ${appDir} 2770 homebase homebase -"
    "d ${dataDir} 0750 homebase homebase -"
    "d ${backupDir} 0750 homebase homebase -"
  ];

  security.acme = lib.mkIf declared {
    acceptTerms = true;
    certs.${domain} = {
      dnsProvider = "cloudflare";
      dnsResolver = "1.1.1.1:53";
      credentialFiles.CLOUDFLARE_DNS_API_TOKEN_FILE = "/run/secrets/cloudflare-dns-token";
      keyType = "ec256";
      group = "nginx";
      reloadServices = [ "nginx.service" ];
    };
  };

  services.nginx = lib.mkIf declared {
    enable = true;
    recommendedTlsSettings = true;
    recommendedGzipSettings = true;
    recommendedOptimisation = true;
    upstreams."homebase" = {
      servers."127.0.0.1:8765" = { };
      extraConfig = "keepalive 16;";
    };
    virtualHosts.${domain} = {
      useACMEHost = domain;
      onlySSL = true;
      inherit listen;
      extraConfig = tailnetOnly + "client_max_body_size 52m;\n";
      locations."/mcp" = {
        proxyPass = "http://127.0.0.1:8766";
        recommendedProxySettings = true;
        extraConfig = ''
          proxy_read_timeout 3h;
          proxy_buffering off;
        '';
      };
      locations."/" = {
        proxyPass = "http://homebase";
        recommendedProxySettings = true;
        extraConfig = ''
          proxy_http_version 1.1;
          proxy_set_header Connection "";
          proxy_read_timeout 60s;
        '';
      };
    };
  };

  systemd.services.homebase = {
    description = "homeBase personal store (private UI/API on :8765, MCP on :8766)";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    unitConfig.ConditionPathExists = "${appDir}/hub/main.py";
    environment = {
      HUB_DATA_DIR = dataDir;
      HUB_PRIVATE_HOSTS = domain;
      HUB_ALLOWED_HOSTS = "${domain},127.0.0.1:8766,localhost:8766";
    };
    serviceConfig = {
      Type = "simple";
      User = "homebase";
      Group = "homebase";
      WorkingDirectory = appDir;
      ExecStart = "${appDir}/.venv/bin/python -m hub.main --data ${dataDir} serve --private-port 8765 --mcp-port 8766";
      Restart = "on-failure";
      RestartSec = 5;
      NoNewPrivileges = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ReadWritePaths = [ baseDir ];
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
      UMask = "0027";
    };
  };

  systemd.services.homebase-backup = {
    description = "Daily online SQLite backup and portable export for homeBase";
    unitConfig.ConditionPathExists = "${dataDir}/hub.sqlite";
    serviceConfig = {
      Type = "oneshot";
      User = "homebase";
      Group = "homebase";
      ExecStart = "${backupScript}/bin/homebase-backup";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ReadWritePaths = [ dataDir backupDir ];
      UMask = "0027";
    };
  };

  systemd.timers.homebase-backup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "02:15";
      Persistent = true;
      RandomizedDelaySec = "5m";
    };
  };
}
