{
  description = "Sander's homelab";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    disko.url = "github:nix-community/disko/latest";
    disko.inputs.nixpkgs.follows = "nixpkgs";

    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { nixpkgs, disko, sops-nix, ... }: {
    nixosConfigurations.elitedesk = nixpkgs.lib.nixosSystem {
      modules = [
        disko.nixosModules.disko
        sops-nix.nixosModules.sops
        ./hosts/elitedesk/disko.nix
        ./hosts/elitedesk/disko-data.nix
        ./hosts/elitedesk/hardware-configuration.nix
        ./hosts/elitedesk/configuration.nix
      ];
    };
  };
}
