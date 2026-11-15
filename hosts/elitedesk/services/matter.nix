# matterjs-server (not in nixpkgs, so it runs as a container).
# Port 5580 is only reachable via localhost and Tailscale (firewall).
{
  virtualisation.oci-containers.containers.matterjs-server = {
    image = "ghcr.io/matter-js/matterjs-server:stable";
    volumes = [ "/var/lib/matter:/data" ];
    environment = {
      PRIMARY_INTERFACE = "eno1";
      BLE_PROXY = "true";
      TZ = "Europe/Amsterdam";
      LOG_LEVEL = "info";
    };
    extraOptions = [ "--network=host" ];
  };

  systemd.tmpfiles.rules = [ "d /var/lib/matter 0750 root root -" ];

  systemd.services.podman-matterjs-server = {
    after = [ "otbr-agent.service" ];
    wants = [ "otbr-agent.service" ];
  };
}
