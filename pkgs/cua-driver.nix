# Cua Driver (github.com/trycua/cua): an MCP server that lets Claude Code see and drive macOS apps.
# The upstream flake only builds Linux, so this repackages the notarized macOS release, pinned to the
# same version and hash as Homebrew's `cuadriver` cask. Bump: new version + `nix-prefetch-url <url>`.
# The bundle is left exactly as signed (no fixup), so `codesign --verify` and the TCC grants hold.
{ lib, stdenvNoCC, fetchurl }:

stdenvNoCC.mkDerivation rec {
  pname = "cua-driver";
  version = "0.82.1";

  src = fetchurl {
    url = "https://github.com/trycua/cua/releases/download/cua-driver-rs-v${version}/cua-driver-rs-${version}-darwin-universal.tar.gz";
    sha256 = "586c628a976251254a5373b388fd96b660208191a82d685d36b9245a4ff4a260";
  };

  sourceRoot = "cua-driver-rs-${version}-darwin-universal";
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    mkdir -p $out/share/cua-driver
    cp -R CuaDriver.app $out/share/cua-driver/
  '';

  meta = {
    description = "Background desktop automation driver for AI agents";
    homepage = "https://cua.ai/cua-driver";
    license = lib.licenses.mit;
    platforms = [ "aarch64-darwin" "x86_64-darwin" ];
  };
}
