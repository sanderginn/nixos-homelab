# Lights web app (Matter control). Copy app.py and index.html from /opt/lights
# on the Odroid into ./lights/ next to this file.
{ pkgs, ... }:

let
  py = pkgs.python3Packages;

  # Same version as in the Odroid's venv. (nixpkgs has a different, older
  # matter-python-client built from the matterjs-server repo.)
  matter-python-client = py.buildPythonPackage rec {
    pname = "matter-python-client";
    version = "1.4.0";
    pyproject = true;
    src = py.fetchPypi {
      pname = "matter_python_client";
      inherit version;
      hash = "sha256-g8bGcb9Sp/RzVDJAVK94/p+bDeY2qmol+jmmejMzlnw=";
    };
    build-system = [ py.setuptools ];
    dependencies = [ py.aiohttp py.dacite py.orjson ];
    doCheck = false;
    pythonImportsCheck = [ "matter_server.client" ];
  };

  pythonEnv = pkgs.python3.withPackages (ps: [ ps.aiohttp matter-python-client ]);

  app = ./lights;
in
{
  systemd.services.lights = {
    description = "Lights web app (Matter control)";
    after = [ "network-online.target" "podman-matterjs-server.service" ];
    wants = [ "network-online.target" "podman-matterjs-server.service" ];
    wantedBy = [ "multi-user.target" ];

    environment = {
      MATTER_URL = "ws://127.0.0.1:5580/ws";
      HOST = "0.0.0.0";
      PORT = "8080";
    };

    serviceConfig = {
      ExecStart = "${pythonEnv}/bin/python ${app}/app.py";
      WorkingDirectory = "${app}";
      DynamicUser = true;
      StateDirectory = "lights";
      StateDirectoryMode = "0750";
      Restart = "always";
      RestartSec = 5;

      # Same hardening as on the Odroid
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
      RestrictNamespaces = true;
      LockPersonality = true;
      MemoryMax = "150M";
    };
  };

  # Reachable over Tailscale by default. Uncomment to also allow phones etc.
  # on your home network without Tailscale:
  networking.firewall.allowedTCPPorts = [ 8080 ];
}
