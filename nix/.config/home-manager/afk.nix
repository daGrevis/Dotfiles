# The afk command, which the timer and you start. See afk/README.md in this
# repository.
{ lib
, writeShellScriptBin
, coreutils
, findutils
, gnugrep
, gnused
, gawk
, git
, util-linux
, dotfilesDirectory
}:
# The script is not copied into the store, so that a change to it applies at
# the next tick without a rebuild.
writeShellScriptBin "afk" ''
  export PATH=${lib.makeBinPath [ coreutils findutils gnugrep gnused gawk git util-linux ]}:$PATH
  exec ${dotfilesDirectory}/afk/afk.sh "$@"
''
