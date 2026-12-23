# The sbox command, which runs claude or codex in a container. See the header
# of sh/sh/sbox.sh in this repository.
{ lib
, stdenv
, writeShellScriptBin
, coreutils
, findutils
, gnugrep
, gnused
, gawk
, curl
, jq
, util-linux
, nix
, docker-client
, claude-code
, codex
, dotfilesDirectory
# The image of sbox-image.nix, which each run uses.
, image
}:
let
  inherit (stdenv.hostPlatform) isLinux;
in
# The script is not copied into the store, so that a change to it applies at
# once, with no rebuild.
#
# On macOS, SBOX_IMAGE is the derivation of the image, and not the image. The
# image is a Linux program, which the Mac cannot build or run, so sbox.sh
# builds it in a container, with nix-store. With no output dependency,
# home-manager only writes the derivation, and the reference to it keeps it
# from the garbage collector.
writeShellScriptBin "sbox" ''
  export SBOX_IMAGE=${if isLinux then image else builtins.unsafeDiscardOutputDependency image.drvPath}
  export PATH=${lib.makeBinPath ([ coreutils findutils gnugrep gnused gawk curl jq util-linux ] ++ lib.optional (!isLinux) nix ++ [ docker-client claude-code codex ])}:$PATH
  exec ${dotfilesDirectory}/sh/sh/sbox.sh "$@"
''
