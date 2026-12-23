{ lib
, stdenvNoCC
, fetchurl
}:
let
  platforms = {
    aarch64-darwin = {
      platform = "darwin-arm64";
      hash = "sha256-oYeuznN6kPcIQIMqcmBaDF1nmD3RXqMwANP6YbC2DGg=";
    };
    x86_64-linux = {
      platform = "linux-x64";
      hash = "sha256-1hcflKACIjc7nX7pO1wFLx2Jd2wLVJ5V4oZiahxDDFY=";
    };
    # For the sbox image on macOS, see sbox.nix.
    aarch64-linux = {
      platform = "linux-arm64";
      hash = "sha256-HhiDG6aVEgyjzLB92z45UJfVySxKSQKVnSL1jInosUc=";
    };
  };
  current = platforms.${stdenvNoCC.hostPlatform.system} or (throw "unsupported platform");
in
stdenvNoCC.mkDerivation rec {
  pname = "claude-code";
  version = "2.1.357";

  src = fetchurl {
    url = "https://registry.npmjs.org/@anthropic-ai/claude-code-${current.platform}/-/claude-code-${current.platform}-${version}.tgz";
    hash = current.hash;
  };

  dontStrip = true;
  dontPatchELF = true;

  installPhase = ''
    mkdir -p $out/bin
    cp claude $out/bin/claude
    chmod +x $out/bin/claude
  '';

  meta = with lib; {
    description = "An agentic coding tool that lives in your terminal";
    homepage = "https://github.com/anthropics/claude-code";
    mainProgram = "claude";
  };
}
