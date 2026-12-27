#!/usr/bin/env bash

set -euo pipefail

user=${SUDO_USER:?run with sudo}

as_user() {
  sudo -u "$user" -i env XDG_RUNTIME_DIR="/run/user/$(id -u "$user")" "$@"
}

# The profiles of the user, home-manager included, are in ~/.local/state/nix.
# Root deletes the generations in /nix/var/nix/profiles. Each run deletes its
# own generations and then collects the garbage.
as_user nix-collect-garbage --delete-older-than 14d
nix-collect-garbage --delete-older-than 14d
if [[ $(uname) == Linux ]]; then
  # Removes the boot entries of the deleted system generations.
  /nix/var/nix/profiles/system/bin/switch-to-configuration boot
fi

# Since Docker 23, prune removes only the anonymous volumes that no container
# uses. Named volumes stay. Skip if Docker is not installed or not running.
if as_user docker info &>/dev/null; then
  as_user docker volume prune --force
fi
