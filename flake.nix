{
  description = "Cortex: minimal NixOS home server configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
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

  outputs = { self, nixpkgs, sops-nix, preservation, lanzaboote, ... }: {
    nixosConfigurations.cortex = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = { inherit self; };
      modules = [
        sops-nix.nixosModules.sops
        preservation.nixosModules.preservation
        lanzaboote.nixosModules.lanzaboote
        ./modules/configuration.nix
        ./modules/hardware.nix
      ];
    };
  };
}
