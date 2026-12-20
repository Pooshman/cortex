{
  description = "Cortex: minimal NixOS home server configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # Only claude-code and codex track unstable so offloaded agent CLIs stay current.
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    preservation.url = "github:nix-community/preservation";
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, nixpkgs-unstable, sops-nix, preservation, lanzaboote, ... }: let
    aiCliOverlay = final: prev: let
      unstable = import nixpkgs-unstable {
        system = prev.stdenv.hostPlatform.system;
        config.allowUnfreePredicate = pkg: nixpkgs-unstable.lib.getName pkg == "claude-code";
      };
    in {
      inherit (unstable) claude-code codex;
    };
  in {
    nixosConfigurations.cortex = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = { inherit self; };
      modules = [
        {
          nixpkgs.overlays = [ aiCliOverlay ];
          nixpkgs.config.allowUnfreePredicate = p: nixpkgs.lib.getName p == "claude-code";
        }
        sops-nix.nixosModules.sops
        preservation.nixosModules.preservation
        lanzaboote.nixosModules.lanzaboote
        ./modules/configuration.nix
        ./modules/hardware.nix
      ];
    };
  };
}
