# Cloudflare DNS as code for poosh.dev via DNSControl (reconciles on deploy and daily).
{ config, lib, pkgs, ... }:
let
  declared = builtins.pathExists (config.cortex.secrets.dir + "/dns.sops.yaml");
  zone = ../dns;
  applyScript = pkgs.writeShellScript "cortex-dns-apply" ''
    set -euo pipefail
    CLOUDFLARE_API_TOKEN=$(<"$CREDENTIALS_DIRECTORY/token"); export CLOUDFLARE_API_TOKEN
    cd ${zone}
    if ${pkgs.dnscontrol}/bin/dnscontrol preview --config dnsconfig.js --creds creds.json --expect-no-changes; then
      echo "DNS in sync with dns/dnsconfig.js"
      exit 0
    fi
    ${pkgs.dnscontrol}/bin/dnscontrol push --config dnsconfig.js --creds creds.json
  '';
in {
  config = lib.mkIf declared {
    cortex.secrets.catalog.cloudflare-dns-token = {
      role = "dns";
      restartUnits = [ "cortex-dns.service" ];
    };
    users.users.cortex-dns = { isSystemUser = true; group = "cortex-dns"; };
    users.groups.cortex-dns = { };

    systemd.services.cortex-dns = {
      description = "Apply poosh.dev DNS from dns/dnsconfig.js";
      after = [ "network-online.target" "sops-install-secrets.service" ];
      wants = [ "network-online.target" ];
      restartTriggers = [ zone ];
      serviceConfig = {
        Type = "oneshot";
        LoadCredential = "token:/run/secrets/cloudflare-dns-token";
        User = "cortex-dns";
        Group = "cortex-dns";
        ExecStart = applyScript;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
        TimeoutStartSec = "5min";
      };
    };

    systemd.timers.cortex-dns = {
      wantedBy = [ "timers.target" ];
      restartTriggers = [ zone ];
      timerConfig = {
        OnCalendar = "daily";
        RandomizedDelaySec = "1h";
        Persistent = true;
        OnActiveSec = "1s";
      };
    };
  };
}
