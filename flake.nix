{
  description = "NixOS Base Configuration";

  inputs = {
    codex.url = "github:sadjow/codex-cli-nix";
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, home-manager, codex, ... }@inputs: {
    nixosConfigurations = {
      hyperv = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          ./hosts/hyperv/hardware.nix
          ./hosts/hyperv/default.nix
          ./modules/core/default.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.extraSpecialArgs = { inherit inputs; };
            home-manager.backupFileExtension = "backup";
            home-manager.users.onez = import ./home/onez-hyperv.nix;
          }
        ];
      };
    };
  };
}
