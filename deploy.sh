#!/usr/bin/env bash
set -euo pipefail
action="${1:-switch}"
nix run nixpkgs#nixos-rebuild-ng -- "$action" \
  --flake .#elitedesk \
  --target-host root@elitedesk \
  --build-host root@elitedesk