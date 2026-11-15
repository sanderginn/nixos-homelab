{
  description = "Sander's homelab";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    disko.url = "github:nix-community/disko/latest";
    disko.inputs.nixpkgs.follows = "nixpkgs";

    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";

    # Hermes builds against its own nixpkgs (nixos-unstable), so no `follows`.
    hermes-agent.url = "github:NousResearch/hermes-agent";
    hermes-official-plugins = {
      url = "github:NousResearch/hermes-official-plugins";
      flake = false;
    };
  };

  outputs = inputs@{ nixpkgs, disko, sops-nix, hermes-agent, ... }: {
    nixosConfigurations.elitedesk = nixpkgs.lib.nixosSystem {
      specialArgs = { inherit inputs; };
      modules = [
        disko.nixosModules.disko
        sops-nix.nixosModules.sops
        hermes-agent.nixosModules.default
        ./hosts/elitedesk/disko.nix
        ./hosts/elitedesk/disko-data.nix
        ./hosts/elitedesk/hardware-configuration.nix
        ./hosts/elitedesk/configuration.nix
      ];
    };

    devShells = nixpkgs.lib.genAttrs [ "aarch64-darwin" "x86_64-darwin" "x86_64-linux" ] (system:
      let pkgs = nixpkgs.legacyPackages.${system}; in {
        default = pkgs.mkShell {
          packages = with pkgs; [ sops age ssh-to-age nixos-rebuild-ng ];
        };
      });
  };
}
