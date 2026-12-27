#!/usr/bin/env bash

set -euo pipefail

user=${SUDO_USER:?run with sudo}

as_user() {
  sudo -u "$user" -i env XDG_RUNTIME_DIR="/run/user/$(id -u "$user")" "$@"
}

nix-channel --update
as_user nix-channel --update
if [[ $(uname) == Linux ]]; then
  nixos-rebuild switch
fi
as_user home-manager switch
if [[ $(uname) == Darwin ]]; then
  # Without NixOS, Nix is in the default profile. The restart of the daemon
  # comes after home-manager, which needs the daemon.
  nix-env --profile /nix/var/nix/profiles/default --file '<nixpkgs>' --install --attr nix cacert
  launchctl kickstart -k system/org.nixos.nix-daemon
  # --greedy also upgrades the casks that update themselves.
  as_user brew update
  as_user brew upgrade --greedy
fi
