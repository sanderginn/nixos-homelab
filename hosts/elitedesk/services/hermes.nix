# Hermes Agent: backend for the Hermes Desktop app, reachable over Tailscale only.
# Model: your Claude Pro subscription, through Hermes' official
# "Claude Subscription DirectSDK" plugin and the official Claude Code CLI.
{ config, pkgs, lib, inputs, ... }:

let
  # Full MagicDNS name of this machine. Don't use plain "elitedesk": on the
  # machine itself that resolves to 127.0.0.2.
  tailscaleName = "elitedesk.tail1ff449.ts.net"; # <-- your tailnet name

  # The plugin lives in a subdirectory of Nous' official plugins repo
  # (flake input `hermes-official-plugins`).
  claudeSubscriptionPlugin = pkgs.runCommand "claude-subscription-directsdk" { } ''
    cp -r ${inputs.hermes-official-plugins}/claude-subscription-directsdk $out
  '';
in
{
  # Claude Code is unfree; allow just this one package.
  nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "claude-code" ];

  # --- Secrets (from sops) ---------------------------------------------------
  sops.secrets.hermes_desktop_token = {
    owner = "hermes";
    mode = "0600";
    restartUnits = [ "hermes-backend.service" ];
  };

  # --- Hermes ------------------------------------------------------------------
  services.hermes-agent = {
    enable = true;

    # Not via extraPlugins: Hermes copies provider plugins with their
    # permissions, and a read-only copy from the Nix store can't be moved
    # into place ("Permission denied"). hermes-plugin-sync below installs a
    # writable copy instead.
    extraPackages = [ pkgs.claude-code ]; # the plugin drives this CLI

    settings.model = {
      provider = "claude-subscription-directsdk-experimental";
      default = "sonnet";
    };

    # `hermes serve`: what Hermes Desktop connects to (port 9119).
    backend = {
      mode = "serve";
      host = tailscaleName;
      waitFor = "hostname"; # waits until Tailscale is up at boot
      sessionTokenFile = config.sops.secrets.hermes_desktop_token.path;
    };
  };

  # Writable copy of the Claude subscription plugin in HERMES_HOME/plugins,
  # refreshed before every start of the Hermes services.
  systemd.services.hermes-plugin-sync = {
    description = "Install Hermes plugins (writable copy)";
    wantedBy = [ "hermes-agent.service" "hermes-backend.service" ];
    before = [ "hermes-agent.service" "hermes-backend.service" ];
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      User = "hermes";
      Group = "hermes";
    };
    script = ''
      plugins=/var/lib/hermes/.hermes/plugins
      mkdir -p "$plugins"
      rm -rf "$plugins/claude-subscription-directsdk"
      cp -r --no-preserve=mode ${claudeSubscriptionPlugin} "$plugins/claude-subscription-directsdk"
    '';
  };

  # Restart Hermes when the plugin changes
  systemd.services.hermes-agent.restartTriggers = [ claudeSubscriptionPlugin ];
  systemd.services.hermes-backend.restartTriggers = [ claudeSubscriptionPlugin ];
}
