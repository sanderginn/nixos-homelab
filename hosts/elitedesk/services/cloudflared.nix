# Cloudflare Tunnel for jots.ginn.it (token-based, managed in the Cloudflare dashboard).
{ config, pkgs, ... }:

{
  sops.secrets.cloudflare_tunnel_token = { };

  sops.templates."cloudflared.env" = {
    content = ''
      TUNNEL_TOKEN=${config.sops.placeholder.cloudflare_tunnel_token}
    '';
    restartUnits = [ "cloudflared-tunnel.service" ];
  };

  systemd.services.cloudflared-tunnel = {
    description = "Cloudflare Tunnel";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.cloudflared}/bin/cloudflared tunnel --no-autoupdate run";
      EnvironmentFile = config.sops.templates."cloudflared.env".path;
      DynamicUser = true;
      Restart = "always";
      RestartSec = 5;
    };
  };

  # Larger UDP buffers for cloudflared's QUIC connections
  boot.kernel.sysctl = {
    "net.core.rmem_max" = 7500000;
    "net.core.wmem_max" = 7500000;
  };
}
