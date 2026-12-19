# Secrets via sops-nix unlocked by Cortex's existing TPM-sealed age key (/var/lib/life-os/sops/host-age.cred).
{ config, lib, pkgs, ... }:
let
  cfg = config.cortex.secrets;
  state = "/var/lib/life-os/sops";
  hostKey = "${state}/host-age.cred";
  run = "/run/cortex-sops";
  declared = lib.filterAttrs (_: s: builtins.pathExists (cfg.dir + "/${s.role}.sops.yaml")) cfg.catalog;
  tools = pkgs.symlinkJoin {
    name = "cortex-sops-tools";
    paths = map (n: pkgs.writeShellApplication {
      name = "cortex-sops-${n}";
      runtimeInputs = with pkgs; [ age sops jq coreutils git gnused config.systemd.package ];
      text = builtins.readFile (../sops + "/${n}.sh");
    }) [ "host-key" "put" "recover" ];
  };
in {
  options.cortex.secrets = {
    dir = lib.mkOption {
      type = lib.types.path;
      default = ../secrets;
      description = "Directory containing <role>.sops.yaml encrypted files.";
    };
    catalog = lib.mkOption {
      default = { };
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          role = lib.mkOption { type = lib.types.str; };
          owner = lib.mkOption { type = lib.types.str; default = "root"; };
          key = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; };
          restartUnits = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
        };
      });
    };
  };

  config = {
    sops = {
      useSystemdActivation = true;
      age.keyFile = "${run}/keys.txt";
      age.sshKeyPaths = [ ];
      gnupg.sshKeyPaths = [ ];
      secrets = lib.mapAttrs (_: s: {
        sopsFile = cfg.dir + "/${s.role}.sops.yaml";
        inherit (s) owner restartUnits;
        mode = "0400";
      } // lib.optionalAttrs (s.key != null) { inherit (s) key; }) declared;
    };

    systemd.services.sops-install-secrets = lib.mkIf (declared != { }) {
      after = [ "tpm2.target" ];
      wants = [ "tpm2.target" ];
      unitConfig.RequiresMountsFor = lib.mkForce [ state ];
      unitConfig.ConditionPathExists = hostKey;
      serviceConfig = {
        LoadCredentialEncrypted = "host-age:${hostKey}";
        UMask = "0077";
        ExecStartPre = pkgs.writeShellScript "sops-keys" ''
          mkdir -p ${run}
          cat "$CREDENTIALS_DIRECTORY/host-age" >${run}/keys.txt
          if [ -s ${run}/recovery ]; then echo; cat ${run}/recovery; fi >>${run}/keys.txt
        '';
        ExecStartPost = "${pkgs.coreutils}/bin/rm -f ${run}/keys.txt";
        ExecStopPost = "${pkgs.coreutils}/bin/rm -f ${run}/keys.txt";
      };
    };

    systemd.tmpfiles.rules = [ "d ${state} 0700 root root -" "d ${run} 0700 root root -" ];
    environment.systemPackages = [ tools pkgs.sops ];
  };
}
