# The image that each run of an afk task in the claude or codex mode uses. It is
# a Linux image, also on macOS, where Docker Desktop runs it. See afk.nix.
{ lib
, stdenv
, dockerTools
, writeTextDir
, runCommand
, removeReferencesTo
, bashInteractive
, coreutils
, findutils
, gnugrep
, gnused
, gawk
, diffutils
, gnutar
, gzip
, less
, procps
, which
, git
, curl
, jq
, ripgrep
, nix
, glibc
, gst_all_1
, tzdata
, path
, claude-code
, codex
, username
# Each run is you inside the container, so that the files in the task
# directory belong to you. The Nix store of the image also belongs to you, so
# that nix-shell can add paths to it. These must be the numbers of `id -u` and
# `id -g`.
, uid
, gid
}:
let
  passwd = writeTextDir "etc/passwd" ''
    root:x:0:0:root:/root:/bin/sh
    ${username}:x:${toString uid}:${toString gid}::/tmp:/bin/sh
  '';
  group = writeTextDir "etc/group" ''
    root:x:0:
    users:x:${toString gid}:
  '';
  # The Nix database of the image registers only the closure of contents. This
  # file puts the nixpkgs of NIX_PATH and the time zones in that closure,
  # without links to their files in the root of the image.
  references = writeTextDir "etc/afk-references" ''
    ${path}
    ${tzdata}
  '';
  # claude is a Bun executable, which needs the loader at the path of common
  # Linux distributions. See dontPatchELF in claude-code.nix.
  loader = if stdenv.hostPlatform.isAarch64 then "lib/ld-linux-aarch64.so.1" else "lib64/ld-linux-x86-64.so.2";
  # Only the main program of codex and the host of its code mode, which each
  # current model needs. codex finds the host next to its executable, and rg in
  # the PATH. The main program keeps the paths of the voice runtime in a string
  # for its app-server daemon, which a run does not use. With that closure,
  # codex is 1.1 GB, so remove-references-to removes the paths. See run_agent
  # in afk/agent.sh.
  voice = map lib.getLib [ gst_all_1.gstreamer gst_all_1.gst-plugins-base gst_all_1.gst-plugins-good ];
  codex-bin = runCommand "codex-${codex.version}" {
    nativeBuildInputs = [ removeReferencesTo ];
    disallowedReferences = [ codex ] ++ voice;
  } ''
    mkdir -p $out/bin
    cp ${codex}/bin/codex ${codex}/bin/codex-code-mode-host $out/bin
    remove-references-to ${lib.concatMapStringsSep " " (path: "-t ${path}") voice} $out/bin/codex
  '';
in
dockerTools.streamLayeredImage {
  name = "afk";
  tag = "latest";
  contents = [
    claude-code
    codex-bin
    bashInteractive
    coreutils
    findutils
    gnugrep
    gnused
    gawk
    diffutils
    gnutar
    gzip
    less
    procps
    which
    git
    curl
    jq
    ripgrep
    nix
    dockerTools.usrBinEnv
    dockerTools.binSh
    dockerTools.caCertificates
    passwd
    group
    references
  ];
  includeNixDB = true;
  inherit uid gid;
  uname = username;
  gname = "users";
  extraCommands = ''
    mkdir -p ${dirOf loader} tmp
    ln -s ${glibc}/lib/${baseNameOf loader} ${loader}
  '';
  # The store paths get uid and gid from the arguments above. The Nix database
  # is in this layer, which fakeroot makes as root.
  fakeRootCommands = ''
    chown -R ${toString uid}:${toString gid} nix
    chmod 1777 tmp
  '';
  config.Env = [
    "PATH=/bin:/usr/bin"
    "NIX_PATH=nixpkgs=${path}"
    "NIX_CONFIG=sandbox = false\nexperimental-features = nix-command flakes"
    "TZDIR=${tzdata}/share/zoneinfo"
    "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
    "NIX_SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
    "USER=${username}"
    "DISABLE_UPDATES=1"
    "DISABLE_INSTALLATION_CHECKS=1"
  ];
}
