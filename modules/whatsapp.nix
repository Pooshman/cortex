# 24/7 read-only WhatsApp archive & MCP server on Cortex (https://whatsapp.poosh.dev/mcp).
# Runs openclaw/wacli (`sync --follow`) as unprivileged user `whatsapp` under /persist/var/lib/whatsapp,
# paired once via QR code (`whatsapp-auth`), and exposes a strictly read-only Bearer-authenticated MCP server
# over tailnet-only HTTPS (WACLI_READONLY=1, zero send/mutate tools).
{ config, lib, pkgs, ... }:
let
  domain = "whatsapp.poosh.dev";
  declared = builtins.pathExists (config.cortex.secrets.dir + "/dns.sops.yaml");
  baseDir = "/var/lib/whatsapp";
  storeDir = "${baseDir}/store";
  tokenFile = "${baseDir}/mcp-token";
  wacli = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "wacli";
    version = "0.28.0";
    src = pkgs.fetchurl {
      url = "https://github.com/openclaw/wacli/releases/download/v${version}/wacli_${version}_linux_amd64.tar.gz";
      sha256 = "cda688e7381c047c7cb2d4ad1dcedb8f52c91ad3086ea8a5f3a7a2ba77f01e1d";
    };
    nativeBuildInputs = [ pkgs.autoPatchelfHook ];
    buildInputs = [ pkgs.stdenv.cc.cc.lib ];
    sourceRoot = ".";
    installPhase = ''
      install -Dm755 wacli $out/bin/wacli
    '';
  };
  whatsappAuth = pkgs.writeShellApplication {
    name = "whatsapp-auth";
    runtimeInputs = [ wacli pkgs.systemd ];
    text = ''
      set -euo pipefail
      echo "Linking WhatsApp companion device into ${storeDir}..."
      echo "Open WhatsApp on your phone -> Settings -> Linked Devices -> Link a Device and scan the QR code below."
      /run/wrappers/bin/sudo -u whatsapp ${wacli}/bin/wacli --store "${storeDir}" auth
      /run/wrappers/bin/sudo systemctl start whatsapp-sync.service
      systemctl is-active whatsapp-sync.service whatsapp-mcp.service
    '';
  };
  tailnetOnly = ''
    allow 100.64.0.0/10;
    allow fd7a:115c:a1e0::/48;
    deny all;
  '';
  listen = [
    { addr = "0.0.0.0"; port = 443; ssl = true; }
    { addr = "[::]"; port = 443; ssl = true; }
  ];
in {
  users.groups.whatsapp = { };
  users.users.whatsapp = {
    isSystemUser = true;
    group = "whatsapp";
    home = baseDir;
  };
  users.users.pooshman.extraGroups = [ "whatsapp" ];
  environment.systemPackages = [ wacli whatsappAuth ];

  systemd.tmpfiles.rules = [
    "d ${baseDir} 0750 whatsapp whatsapp -"
    "d ${storeDir} 0750 whatsapp whatsapp -"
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
    virtualHosts.${domain} = {
      useACMEHost = domain;
      onlySSL = true;
      inherit listen;
      extraConfig = tailnetOnly;
      locations."/" = {
        proxyPass = "http://127.0.0.1:8776";
        recommendedProxySettings = true;
        extraConfig = ''
          proxy_read_timeout 120s;
          proxy_buffering off;
        '';
      };
    };
  };

  # Continuous 24/7 WhatsApp sync daemon (starts automatically once paired via `whatsapp-auth`).
  systemd.services.whatsapp-sync = {
    description = "24/7 WhatsApp local archive sync (wacli)";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    unitConfig.ConditionPathExists = "${storeDir}/session.db";
    serviceConfig = {
      Type = "simple";
      User = "whatsapp";
      Group = "whatsapp";
      WorkingDirectory = baseDir;
      ExecStart = "${wacli}/bin/wacli --store ${storeDir} sync --follow";
      Restart = "on-failure";
      RestartSec = 10;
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

  # Strictly read-only MCP HTTP server on loopback :8776 (Bearer token auto-generated in /var/lib/whatsapp/mcp-token).
  systemd.services.whatsapp-mcp = {
    description = "Strictly read-only WhatsApp MCP server";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    environment = {
      WACLI_BIN = "${wacli}/bin/wacli";
      WACLI_STORE_DIR = storeDir;
      WACLI_READONLY = "1";
      WHATSAPP_MCP_TOKEN_FILE = tokenFile;
      WHATSAPP_MCP_HOST = "127.0.0.1";
      WHATSAPP_MCP_PORT = "8776";
    };
    serviceConfig = {
      Type = "simple";
      User = "whatsapp";
      Group = "whatsapp";
      WorkingDirectory = baseDir;
      ExecStartPre = pkgs.writeShellScript "whatsapp-mcp-init-token" ''
        set -euo pipefail
        if [ ! -s "${tokenFile}" ]; then
          umask 0077
          ${pkgs.openssl}/bin/openssl rand -hex 32 > "${tokenFile}"
          chmod 0600 "${tokenFile}"
        fi
      '';
      ExecStart = "${pkgs.python3}/bin/python3 -I ${../scripts/whatsapp-mcp.py}";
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
}
