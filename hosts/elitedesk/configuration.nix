{ config, pkgs, ... }:

let
  # <-- paste your public key(s) here (cat ~/.ssh/id_ed25519.pub)
  sshKeys = [
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQDgapp0Ed4ytbVzYf/Qpsr5ZCBMi76m/Irg6G5WfytBBrKv1xhCVyJ/VtL4WXknybeXG9hlyLAV7v2oTb9guHv1OCVi/KQAK6xvEDyfWCvq+sJnUXeQBibMpMG7a3rBNKeGefWXBPXVwjVrL2ELx9vtCAyEVu11YUIo6D71f1yRwd+H9CNCndj4yrAlbV59vyMum0/Wmtu0Y5ekbl9BaI67/X4w7CBNyXvg+32kk71fQtxHkPlVwPqKDApJ57wfpppdassm7AY2IDyrLhj/F0Rcng/aiDUf3g1pbCN9izBTvrMpTAjpyVbTuZYKI5t/D6GdqL9jNMS0wzQUsgoDpnY5z44OnQMBPJ/XjR4LyxA2YwRup7jOctoZN4xx3MWxzlvfDtDSwr0Kciix5VHQi8EQtJlCVxu9Wp4k7qTuo0MRJhe0I9AsQgc1NLxm0LI62pGwQYzC5yBQi2PqFbH3FukzjUNz37BBdxrws4kDso/HCrzq7GepqJAn6bVBgsyDg9zV3e+9eFdncp9BHTkbwmERC5qLwI64JQz1EhGc/DJsyWCZoHo72LW1kjfaGSdXk2zbyZgO+mQSssBCiOuu02Mop83BbaTsVv5/lWywREpGUSPsY+js+/qhxRgPi8jPrwKaXmVzCOfXV17iBPt3yB7mULSVNmDYrU/8OIW7dGCoPw== sander@ginn.it"
  ];
in
{
  imports = [
    ./services/secrets.nix
    ./services/snapshots.nix
    ./services/karakeep.nix
    ./services/hermes.nix

    # Enabled at the cutover in step 4:
    # ./services/cloudflared.nix
    # ./services/otbr.nix
    # ./services/matter.nix
    # ./services/lights.nix
  ];

  nixpkgs.hostPlatform = "x86_64-linux";

  # --- Boot -----------------------------------------------------------------
  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 10;
  boot.loader.efi.canTouchEfiVariables = true;

  hardware.enableRedistributableFirmware = true;
  hardware.cpu.intel.updateMicrocode = true;

  # --- Basics ---------------------------------------------------------------
  networking.hostName = "elitedesk";
  time.timeZone = "Europe/Amsterdam";
  i18n.defaultLocale = "en_US.UTF-8";

  zramSwap.enable = true;
  services.fstrim.enable = true;
  # SMART monitoring for HDD
  services.smartd.enable = true;

  # --- Access ---------------------------------------------------------------
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "prohibit-password"; # keys only; used for deploys
    };
  };

  users.users.sander = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = sshKeys;
  };
  users.users.root.openssh.authorizedKeys.keys = sshKeys;

  # No passwords on this box at all, so sudo can't ask for one.
  security.sudo.wheelNeedsPassword = false;

  # --- Network --------------------------------------------------------------
  networking.firewall.enable = true;

  services.tailscale = {
    enable = true;
    openFirewall = true;
  };
  networking.firewall.trustedInterfaces = [ "tailscale0" ];

  # --- Nix ------------------------------------------------------------------
  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    trusted-users = [ "root" "@wheel" ];
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };
  nix.optimise.automatic = true;

  environment.systemPackages = with pkgs; [ git vim htop usbutils pciutils ];

  # Set once at install time; don't change it on upgrades.
  system.stateVersion = "26.05";
}
