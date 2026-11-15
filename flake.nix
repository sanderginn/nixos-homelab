{
  description = "Sander's homelab";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    disko.url = "github:nix-community/disko/latest";
    disko.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { nixpkgs, disko, ... }: {
    nixosConfigurations.elitedesk = nixpkgs.lib.nixosSystem {
      modules = [
        disko.nixosModules.disko
        ./hosts/elitedesk/disko.nix
        ./hosts/elitedesk/disko-data.nix
        ./hosts/elitedesk/hardware-configuration.nix
        ./hosts/elitedesk/configuration.nix
      ];
    };
  };
}
