# The afk command, which the timer and you start. See afk/README.md in this
# repository.
{ lib
, stdenv
, writeShellScriptBin
, coreutils
, findutils
, gnugrep
, gnused
, gawk
, git
, curl
, jq
, util-linux
, nix
, docker-client
, claude-code
, codex
, dotfilesDirectory
# The image of afk-image.nix, which each run in the claude or codex mode uses.
, image
}:
let
  inherit (stdenv.hostPlatform) isLinux;
in
# The script is not copied into the store, so that a change to it applies at
# the next tick without a rebuild.
#
# On macOS, AFK_IMAGE is the derivation of the image, and not the image. The
# image is a Linux program, which the Mac cannot build or run, so agent.sh
# builds it in a container, with nix-store. With no output dependency,
# home-manager only writes the derivation, and the reference to it keeps it
# from the garbage collector.
writeShellScriptBin "afk" ''
  export AFK_IMAGE=${if isLinux then image else builtins.unsafeDiscardOutputDependency image.drvPath}
  export PATH=${lib.makeBinPath ([ coreutils findutils gnugrep gnused gawk git curl jq util-linux ] ++ lib.optional (!isLinux) nix ++ [ docker-client claude-code codex ])}:$PATH
  exec ${dotfilesDirectory}/afk/afk.sh "$@"
''
