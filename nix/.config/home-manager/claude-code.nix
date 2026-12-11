{ lib
, stdenvNoCC
, fetchurl
}:
let
  platforms = {
    aarch64-darwin = {
      platform = "darwin-arm64";
      hash = "sha256-i7gC7THR3GvRzXg27wrVK4F1YOVq01BCbXOhwyc70pk=";
    };
    x86_64-linux = {
      platform = "linux-x64";
      hash = "sha256-4v6GYPDkckMX+wjP1myQ3oxv0bGIVxDsQ+EbMIshA2U=";
    };
    # For the afk image on macOS, see afk.nix.
    aarch64-linux = {
      platform = "linux-arm64";
      hash = "sha256-14RSA+B9cSHhfqpaAPBOUAnRM5pR35c/s/bMg3Cq7BQ=";
    };
  };
  current = platforms.${stdenvNoCC.hostPlatform.system} or (throw "unsupported platform");
in
stdenvNoCC.mkDerivation rec {
  pname = "claude-code";
  version = "2.1.341";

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
